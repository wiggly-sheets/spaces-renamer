@import Foundation;
@import CoreText;
#import "SRHookInternal.h"
#import "ZKSwizzle.h"
#import <QuartzCore/QuartzCore.h>
#import <Cocoa/Cocoa.h>
#import <notify.h>
#import <os/signpost.h>
#import <unistd.h>

#ifndef SPACES_RENAMER_VERSION
#define SPACES_RENAMER_VERSION "unknown"
#endif
#ifndef SPACES_RENAMER_BUILD
#define SPACES_RENAMER_BUILD "unknown"
#endif

// Data channel between the app and the plugin: preference domains, not files.
//
// WindowManager (which draws the Spaces bar from macOS 27) runs under
// /System/Library/Sandbox/Profiles/com.apple.WindowManager.sb: `(deny default)`, no file reads
// under ~/Library, but `user-preference-read` for the `com.apple.dock` domain and
// `user-preference-write` for its own `com.apple.WindowManager` domain. Dock is unsandboxed.
// So:
//   - the app publishes names and the current layout as keys of the `com.apple.dock` domain,
//     which every host can read;
//   - the plugin publishes its status marker in the host's own domain, which the host can
//     write and the app can read.
// The hook test redirects both to a throwaway domain through SPACES_RENAMER_DOMAIN; no host
// process ever sets that variable.
static NSString *const kNamesDomain = @"com.apple.dock";
static NSString *const kNamesKey = @"SpacesRenamerNames";       // { space uuid : name }
static NSString *const kMonitorsKey = @"SpacesRenamerMonitors"; // CGSCopyManagedDisplaySpaces array
static NSString *const kStatusKey = @"SpacesRenamerPlugin";     // status marker dictionary
// com.apple.spaces' spans-displays, copied by the app: YES when desktops are numbered across
// displays because they share spaces.
static NSString *const kSpansKey = @"SpacesRenamerSpansDisplays";

static NSString *testDomain(void) {
  const char *override = getenv("SPACES_RENAMER_DOMAIN");
  return (override && *override) ? [NSString stringWithUTF8String:override] : nil;
}

static NSString *namesDomain(void) {
  return testDomain() ?: kNamesDomain;
}

static NSString *statusDomain(void) {
  return testDomain() ?: [NSBundle mainBundle].bundleIdentifier;
}

static id readPreference(NSString *key, NSString *domain) {
  CFPropertyListRef value = CFPreferencesCopyAppValue((CFStringRef)key, (CFStringRef)domain);
  return value ? [(id)value autorelease] : nil;
}

// Status marker read by the app's diagnostics pane. Written once when the dylib loads into
// the host and once more when the Spaces bar hook first fires, so the app can tell
// "installed but never injected" from "injected but the layer tree changed again".
void writePluginStatus(BOOL hookFired) {
  @autoreleasepool {
    // A process with no bundle identifier has no domain to write to. DYLD injects into
    // command-line tools too, so this can happen for real.
    NSString *domain = statusDomain();
    if (domain.length == 0) {
      return;
    }
    NSMutableDictionary *status = [NSMutableDictionary dictionary];
    if (hookFired) {
      id previous = readPreference(kStatusKey, domain);
      if ([previous isKindOfClass:[NSDictionary class]]) {
        [status addEntriesFromDictionary:previous];
      }
      status[@"FirstHookAt"] = [NSDate date];
    } else {
      status[@"Version"] = @SPACES_RENAMER_VERSION;
      status[@"Build"] = @SPACES_RENAMER_BUILD;
      status[@"HostPID"] = @(getpid());
      status[@"HostBundleID"] = [NSBundle mainBundle].bundleIdentifier ?: @"";
      status[@"LoadedAt"] = [NSDate date];
    }
    CFPreferencesSetAppValue((CFStringRef)kStatusKey, (CFPropertyListRef)status, (CFStringRef)domain);
    CFPreferencesAppSynchronize((CFStringRef)domain);
  }
}

// The bundle that draws the Spaces bar for a macOS release.
static NSString *const kWindowManagerBundleID = @"com.apple.WindowManager";
static NSString *const kDockBundleID = @"com.apple.dock";

// The Spaces bar host for a macOS release: Dock up to macOS 26, WindowManager from macOS 27.
// Both host processes keep running on macOS 27, so accepting either one would let the Dock
// copy publish a live-looking marker while WindowManager never loaded the hook.
static BOOL isSpacesBarHostBundle(NSString *bundleIdentifier, NSInteger majorVersion) {
  if (bundleIdentifier == nil) {
    return NO;
  }
  NSString *expected = majorVersion >= 27 ? kWindowManagerBundleID : kDockBundleID;
  return [bundleIdentifier isEqualToString:expected];
}

static NSInteger hostMajorVersion(void) {
  return NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;
}

// Injection mechanisms such as DYLD_INSERT_LIBRARIES land this dylib in every process the user
// launches, including command-line tools with no bundle identifier. The swizzles themselves are
// installed at class load (the target's ZKSwizzleInterface style), so every hook path checks
// this before doing any work. The hook test opts in through the domain override.
BOOL isSpacesBarHost(void) {
  static BOOL host;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    host = testDomain() != nil ||
      isSpacesBarHostBundle([NSBundle mainBundle].bundleIdentifier, hostMajorVersion());
  });
  return host;
}

// The legacy Dock layer tree exists only up to macOS 26. macOS 27 draws the Spaces bar in
// WindowManager with named SpacesBar/PreviewLabel layers, so the old path must stay off there:
// otherwise it would inspect every display-width layer in WindowManager and could publish a
// "hook fired" marker without renaming anything.
static BOOL usesLegacyDockPath(void) {
  static BOOL legacy;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    legacy = isSpacesBarHost() && hostMajorVersion() < 27;
  });
  return legacy;
}

#ifndef SPACES_RENAMER_TESTING
__attribute__((constructor))
#endif
static void spacesRenamerDidLoad(void) {
  @autoreleasepool {
    if (!isSpacesBarHost()) {
      return; // loaded into some other process (DYLD injects everywhere) — no-op
    }
    // Gated to the release's real host, so a stray load does nothing.
    SRSpacesBarHookDidLoad();
    writePluginStatus(NO);
  }
}

// Shared with SRSpacesBarHook.m: it applies names on the same text geometry.
char OVERRIDDEN_STRING;
char ORIGINAL_STRING;
char PENDING_APPLY;
char HIDDEN_OPACITY;
static char OVERRIDDEN_WIDTH;
static char OFFSET;
static char NEW_X;
static char TYPE;
static char CACHED_TEXT_LAYER;
static char OBSERVING_PROPERTIES_CHANGED;

#define kMaxDisplays 12

int monitorIndex = 0;

static os_log_t performanceLog(void) {
  static os_log_t log;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    log = os_log_create("com.wiggly-sheets.spaces-renamer", "DockHook");
  });
  return log;
}

static Class textLayerClass(void) {
  static Class layerClass;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    layerClass = NSClassFromString(@"ECTextLayer");
  });
  return layerClass;
}

static void refreshFrames(CALayer *frame) {
  for (CALayer *layer in frame.sublayers) {
    [layer setFrame:layer.frame];
    refreshFrames(layer);
  }
}

static void refreshChangedViews(NSArray<CALayer *> *views) {
  for (CALayer *view in views) {
    [view setFrame:view.frame];
    refreshFrames(view);
  }
}

void srAssign(id object, void *key, id value) {
  objc_setAssociatedObject(object, key, value, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL assignIfChanged(id object, void *key, id value) {
  if (object == nil) {
    return NO;
  }
  id existing = objc_getAssociatedObject(object, key);
  if (existing == value || [existing isEqual:value]) {
    return NO;
  }
  srAssign(object, key, value);
  if (key != &NEW_X) {
    srAssign(object, &NEW_X, nil);
  }
  return YES;
}

static BOOL isDescendant(CALayer *candidate, CALayer *ancestor) {
  for (CALayer *layer = candidate; layer != nil; layer = layer.superlayer) {
    if (layer == ancestor) {
      return YES;
    }
  }
  return NO;
}

static CATextLayer *getTextLayer(CALayer *view) {
  CATextLayer *cached = objc_getAssociatedObject(view, &CACHED_TEXT_LAYER);
  if (cached != nil && isDescendant(cached, view)) {
    return cached;
  }
  if (cached != nil) {
    srAssign(view, &CACHED_TEXT_LAYER, nil);
  }

  CATextLayer *layer = nil;
  if (view.class == textLayerClass()) {
    layer = (CATextLayer *)view;
  } else {
    for (CALayer *sublayer in view.sublayers) {
      CATextLayer *tempLayer = getTextLayer(sublayer);
      if (tempLayer != nil) {
        layer = tempLayer;
        break;
      }
    }
  }
  if (layer != nil) {
    srAssign(view, &CACHED_TEXT_LAYER, layer);
  }
  return layer;
}

static BOOL setOffset(CALayer *view, double offset, bool modify) {
  CATextLayer *textLayer = getTextLayer(view);
  BOOL changed = NO;

  if (textLayer != nil) {
    CALayer *parent = textLayer.superlayer;
    if (modify) {
      id possibleOffset = objc_getAssociatedObject(parent, &OFFSET);
      if (possibleOffset && [possibleOffset isKindOfClass:[NSNumber class]]) {
        changed |= assignIfChanged(
          parent,
          &OFFSET,
          [NSNumber numberWithDouble:offset + [possibleOffset doubleValue]]
        );
      }
    } else {
      changed |= assignIfChanged(parent, &OFFSET, [NSNumber numberWithDouble:offset]);
    }
    for (CALayer *sublayer in parent.sublayers) {
      if (modify) {
        id possibleOffset = objc_getAssociatedObject(sublayer, &OFFSET);
        if (possibleOffset && [possibleOffset isKindOfClass:[NSNumber class]]) {
          changed |= assignIfChanged(
            sublayer,
            &OFFSET,
            [NSNumber numberWithDouble:offset + [possibleOffset doubleValue]]
          );
        }
      } else {
        changed |= assignIfChanged(sublayer, &OFFSET, [NSNumber numberWithDouble:offset]);
      }
    }
  }
  return changed;
}

static BOOL clearOffset(CALayer *view) {
  CATextLayer *textLayer = getTextLayer(view);
  if (textLayer == nil) {
    return NO;
  }

  BOOL changed = NO;
  CALayer *parent = textLayer.superlayer;
  changed |= assignIfChanged(parent, &OFFSET, nil);
  for (CALayer *sublayer in parent.sublayers) {
    changed |= assignIfChanged(sublayer, &OFFSET, nil);
  }
  return changed;
}

static BOOL overrideTextLayer(CALayer *view, NSString *newString, double width, NSString *type) {
  CATextLayer *textLayer = getTextLayer(view);
  BOOL changed = NO;

  if (textLayer != nil) {
    id originalString = objc_getAssociatedObject(textLayer, &ORIGINAL_STRING);
    id currentString = textLayer.string;
    if (
      originalString == nil
      && (
        [currentString isKindOfClass:[NSString class]]
        || [currentString isKindOfClass:[NSAttributedString class]]
      )
    ) {
      srAssign(textLayer, &ORIGINAL_STRING, currentString);
    }

    // OVERRIDDEN_STRING/OVERRIDDEN_WIDTH/TYPE are stored on the textLayer
    // only: enforceTextLayerOverride reads them there, and the parent/sublayer
    // fan-out used to leave the parent's copy stale after SRSpacesBarApplyLabel
    // rewrote the textLayer directly. Keep a single source of truth.
    changed |= assignIfChanged(textLayer, &OVERRIDDEN_STRING, newString);
    changed |= assignIfChanged(textLayer, &TYPE, type);
    if (width != -1) {
      changed |= assignIfChanged(textLayer, &OVERRIDDEN_WIDTH, [NSNumber numberWithDouble:width]);
    }
    if (![textLayer.string isEqual:newString]) {
      textLayer.string = newString;
      changed = YES;
    }
  }
  return changed;
}

static BOOL clearTextLayerOverride(CALayer *view) {
  CATextLayer *textLayer = getTextLayer(view);
  if (textLayer == nil) {
    return NO;
  }

  if (
    objc_getAssociatedObject(textLayer, &OVERRIDDEN_STRING) == nil
    && objc_getAssociatedObject(textLayer, &ORIGINAL_STRING) == nil
  ) {
    return NO;
  }

  BOOL changed = NO;
  changed |= assignIfChanged(textLayer, &OVERRIDDEN_STRING, nil);
  changed |= assignIfChanged(textLayer, &OVERRIDDEN_WIDTH, nil);
  changed |= assignIfChanged(textLayer, &TYPE, nil);

  id originalString = objc_getAssociatedObject(textLayer, &ORIGINAL_STRING);
  if (originalString != nil && ![textLayer.string isEqual:originalString]) {
    textLayer.string = originalString;
    changed = YES;
  }
  srAssign(textLayer, &ORIGINAL_STRING, nil);
  return changed;
}

static void enforceTextLayerOverride(CATextLayer *textLayer) {
  id overridden = objc_getAssociatedObject(textLayer, &OVERRIDDEN_STRING);
  if (![overridden isKindOfClass:[NSString class]] || [textLayer.string isEqual:overridden]) {
    return;
  }

  id currentString = textLayer.string;
  if (
    [currentString isKindOfClass:[NSString class]]
    || [currentString isKindOfClass:[NSAttributedString class]]
  ) {
    srAssign(textLayer, &ORIGINAL_STRING, currentString);
  }
  textLayer.string = overridden;
}

static double getTextSizeHelper(CATextLayer *textLayer, NSString *string) {
  CFRange textRange = CFRangeMake(0, string.length);
  CFMutableAttributedStringRef attributedString = CFAttributedStringCreateMutable(kCFAllocatorDefault, string.length);
  CFAttributedStringReplaceString(attributedString, CFRangeMake(0, 0), (CFStringRef) string);
  CFAttributedStringSetAttribute(attributedString, textRange, kCTFontAttributeName, ((CATextLayer *)textLayer).font);
  CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString(attributedString);
  CFRange fitRange;
  CGSize frameSize = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, textRange, NULL, CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX), &fitRange);
  CFRelease(framesetter);
  CFRelease(attributedString);
  return frameSize.width;
}

static double getTextSize(CALayer *view, NSString *string) {
  CATextLayer *textLayer = getTextLayer(view);
  if (textLayer != nil) {
    static NSCache<NSString *, NSNumber *> *widthCache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      widthCache = [[NSCache alloc] init];
      widthCache.countLimit = 512;
    });
    NSString *cacheKey = [NSString stringWithFormat:
      @"%p|%.3f|%@",
      textLayer.font,
      textLayer.fontSize,
      string
    ];
    NSNumber *cachedWidth = [widthCache objectForKey:cacheKey];
    if (cachedWidth != nil) {
      return cachedWidth.doubleValue;
    }

    // Avoid a CoreText zero-width result for whitespace-only strings.
    double width = getTextSizeHelper(textLayer, [string stringByAppendingString:@".."])
      - getTextSizeHelper(textLayer, @".");
    [widthCache setObject:@(width) forKey:cacheKey];
    return width;
  }
  return -1;
}

static int getSelected(NSArray<CALayer *> *views) {
  for (NSUInteger index = 0; index < views.count; index++) {
    if (views[index].sublayers.count > 1) {
      return (int)index;
    }
  }
  return -1;
}

// The Spaces layout from the window server. The app publishes a copy for the legacy Dock path,
// but that copy can lag by seconds while spaces are rearranged in Mission Control, so the macOS 27
// path reads the layout itself, at most once a frame. The hook test has no window server layout
// and pins the published snapshot instead.
extern int _CGSDefaultConnection(void);
extern CFArrayRef CGSCopyManagedDisplaySpaces(int connection);

static NSArray *currentMonitors(void) {
  // The hook test has no window server layout and the legacy Dock path reads the layout the app
  // publishes, so only the macOS 27 live path asks the window server.
  if (testDomain() == nil && !usesLegacyDockPath()) {
    static NSArray *live;
    static CFTimeInterval readAt;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - readAt >= 1.0 / 60.0) {
      CFArrayRef layout = CGSCopyManagedDisplaySpaces(_CGSDefaultConnection());
      // A window server that answers with nothing is throttled too, so it is not probed on every
      // frame while it is unavailable.
      readAt = now;
      if (layout != NULL) {
        if (live == nil || ![(NSArray *)layout isEqual:live]) {
          [live release];
          live = (NSArray *)layout;
        } else {
          CFRelease(layout);
        }
      }
    }
    if (live != nil) {
      return [[live retain] autorelease];
    }
  }
  // The app publishes names and monitors to the `com.apple.dock` preference domain (readable by
  // every possible host, including the macOS 27 WindowManager sandbox). cfprefsd caches the
  // values, so a fresh read here is cheap and needs no mtime cache.
  id published = readPreference(kMonitorsKey, namesDomain());
  return [published isKindOfClass:[NSArray class]] ? published : nil;
}

// One read of the published data per pass: the names, the layout and the displays' Spaces
// setting. Each label of a pass shares it instead of re-parsing the layout for itself.
@implementation SRHookSnapshot
+ (instancetype)current {
  SRHookSnapshot *snapshot = [[[self alloc] init] autorelease];
  id publishedNames = readPreference(kNamesKey, namesDomain());
  NSArray *monitors = currentMonitors();
  if ([publishedNames isKindOfClass:[NSDictionary class]] && monitors != nil) {
    snapshot.monitors = parseMonitorsFromRaw(publishedNames, monitors);
  } else {
    snapshot.monitors = @[];
  }
  id spans = readPreference(kSpansKey, namesDomain());
  snapshot.spansDisplays = [spans respondsToSelector:@selector(boolValue)] && [spans boolValue];
  return snapshot;
}

- (void)dealloc {
  [_monitors release];
  [super dealloc];
}
@end

// =====================================================================================
// macOS 27+: Mission Control's Spaces bar is drawn by WindowManager, not Dock. The bar and
// label hook lives in SRSpacesBarHook.m; this file only routes -setBounds:/-layoutSublayers
// on the bar and -setString: on its labels there.
// =====================================================================================

@interface CALayer (SpacesRenamerMissionControl)
- (void)sre_applySpaceNamesForFrame:(CGRect)frame;
- (BOOL)sre_isDesktopSwitcherFrame:(CGRect)frame;
- (NSString *)sre_displayUUIDForFrame:(CGRect)frame;
@end

ZKSwizzleInterface(_SRCALayer, CALayer, CALayer);
@implementation _SRCALayer
- (void)setFrame:(CGRect)arg1 {
  // Use a stable geometry/parent prefilter because Mission Control layers vary by macOS release.
  // The legacy path only exists on Dock up to macOS 26; skip it entirely elsewhere so a foreign
  // process never pays for the CoreGraphics display probe or publishes a false handshake.
  if (usesLegacyDockPath() && arg1.origin.x == 0 && self.superlayer.class == [CALayer class]) {
    [self sre_applySpaceNamesForFrame:arg1];
  }

  CGRect orig = arg1;
  id possibleWidth = objc_getAssociatedObject(self, &OVERRIDDEN_WIDTH);
  if (possibleWidth && [possibleWidth isKindOfClass:[NSNumber class]] && self.class == [CALayer class]) {
    arg1.size.width = [possibleWidth doubleValue] + 20;
  }

  int textIndex = self.sublayers.lastObject.class == textLayerClass()
  ? (int)self.sublayers.count - 1
  : -1;

  if (textIndex != -1) {
    id possibleWidth = objc_getAssociatedObject(self.sublayers[textIndex], &OVERRIDDEN_WIDTH);
    if (possibleWidth && [possibleWidth isKindOfClass:[NSNumber class]]) {
      arg1.size.width = [possibleWidth doubleValue];
    }

    id possibleType = objc_getAssociatedObject(self, &TYPE);
    if (possibleType && [possibleType isEqualToString:@"expanded"]) {
      arg1.origin.x = self.superlayer.frame.size.width / 2 - arg1.size.width / 2;
    } else {
      id possibleOffset = objc_getAssociatedObject(self.sublayers[textIndex], &OFFSET);
      id newX = objc_getAssociatedObject(self, &NEW_X);
      if (possibleOffset && [possibleOffset isKindOfClass:[NSNumber class]] && (newX == nil || [newX doubleValue] != arg1.origin.x)) {
        arg1.origin.x += [possibleOffset doubleValue];

        srAssign(self, &NEW_X, @(arg1.origin.x));
      }
    }
  }
  if (arg1.size.width == 0.0 && orig.size.width != 0.0) {
    return ZKOrig(void, orig);
  }

  return ZKOrig(void, arg1);
}

// WindowManager (macOS 27+) lays the Spaces bar out through bounds, never frame.
- (void)setBounds:(CGRect)bounds {
  ZKOrig(void, bounds);
  if ([self.name isEqualToString:kSpacesBarLayerName]) {
    SRSpacesBarApplyNames(self);
  }
}

- (void)layoutSublayers {
  ZKOrig(void);
  if ([self.name isEqualToString:kSpacesBarLayerName]) {
    SRSpacesBarApplyNames(self);
  }
}

@end

// WindowManager's per-space labels: remember the title WindowManager wants ("Desktop N", which
// identifies the space), apply the custom name once the label is in its container, and keep
// the custom name when WindowManager re-applies its own title on later passes. Only acts on
// layers named "PreviewLabel", so it never touches Dock's ECTextLayer labels.
ZKSwizzleInterface(_SRCATextLayer, CATextLayer, CATextLayer);
@implementation _SRCATextLayer
- (void)setString:(id)string {
  if ([self.name isEqualToString:kSpacesBarLabelLayerName]) {
    id overridden = objc_getAssociatedObject(self, &OVERRIDDEN_STRING);
    if ([string isKindOfClass:[NSString class]] && ![string isEqual:overridden]) {
      srAssign(self, &ORIGINAL_STRING, string);
      SRSpacesBarLearnDesktopWord(string);
      // Apply immediately so the first painted frame already carries the custom name. If the
      // container/display is not attached yet, the hook retries over the next frames instead of
      // showing WindowManager's "Desktop N" until its next repaint.
      SRSpacesBarApplyLabel(self);
      overridden = objc_getAssociatedObject(self, &OVERRIDDEN_STRING);
    } else if (![string isKindOfClass:[NSString class]]) {
      SRSpacesBarRevealLabel(self);  // attributed label: nothing to rename
    }
    if ([overridden isKindOfClass:[NSString class]]) {
      string = overridden;
    }
  }
  ZKOrig(void, string);
}
@end

ZKSwizzleInterface(_SRECTextLayer, ECTextLayer, CATextLayer);
@implementation _SRECTextLayer
- (void)setFrame:(CGRect)arg1 {
  if (![objc_getAssociatedObject(self, &OBSERVING_PROPERTIES_CHANGED) boolValue]) {
    @try {
      [self addObserver:self
             forKeyPath:@"propertiesChanged"
                options:NSKeyValueObservingOptionNew
                context:&OBSERVING_PROPERTIES_CHANGED];
      srAssign(self, &OBSERVING_PROPERTIES_CHANGED, @YES);
    } @catch(id anException) {}
  }

  id possibleWidth = objc_getAssociatedObject(self, &OVERRIDDEN_WIDTH);
  if (possibleWidth && [possibleWidth isKindOfClass:[NSNumber class]]) {
    arg1.size.width = [possibleWidth doubleValue];
  }

  ZKOrig(void, arg1);
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-missing-super-calls"
-(void)dealloc {
  if ([objc_getAssociatedObject(self, &OBSERVING_PROPERTIES_CHANGED) boolValue]) {
    @try {
      [self removeObserver:self
                forKeyPath:@"propertiesChanged"
                   context:&OBSERVING_PROPERTIES_CHANGED];
    } @catch(id anException) {}
  }
  ZKOrig(void);
}
#pragma clang diagnostic pop

-(void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  if (context != &OBSERVING_PROPERTIES_CHANGED) {
    ZKOrig(void, keyPath, object, change, context);
    return;
  }
  enforceTextLayerOverride(self);
}

- (id)propertiesChanged {
  return nil;
}

+(NSSet *)keyPathsForValuesAffectingPropertiesChanged {
  return [NSSet setWithObjects:@"string", nil];
}

@end

@implementation CALayer (SpacesRenamerMissionControl)
- (void)sre_applySpaceNamesForFrame:(CGRect)arg1 {
  if ([self sre_isDesktopSwitcherFrame:arg1]) {
    NSOperatingSystemVersion macOS = NSProcessInfo.processInfo.operatingSystemVersion;
    bool bigSurOrNewer = (macOS.majorVersion >= 11 || macOS.minorVersion >= 16);

    CALayer *rootLayer;
    if (bigSurOrNewer) {
      rootLayer = self.superlayer;
    } else {
      rootLayer = self;
    }
    CALayer *switcherContainer = rootLayer.sublayers.lastObject;
    if (switcherContainer.sublayers.count < 2) {
      return;
    }
    NSArray<CALayer *> *unexpandedViews = switcherContainer.sublayers[0].sublayers;
    NSArray<CALayer *> *expandedViews = switcherContainer.sublayers[1].sublayers;

    int numMonitors = MAX((int)unexpandedViews.count, (int)expandedViews.count);

    int selected = getSelected((!unexpandedViews || !unexpandedViews.count) ? expandedViews : unexpandedViews);

    os_log_t log = performanceLog();
    os_signpost_id_t signpostID = os_signpost_id_generate(log);
    os_signpost_interval_begin(log, signpostID, "ApplyNames");

    SRHookSnapshot *snapshot = [SRHookSnapshot current];
    NSArray<Monitor *> *names = snapshot.monitors;
    if (names.count == 0) {
      BOOL layoutChanged = NO;
      NSMutableArray<CALayer *> *viewsNeedingRefresh = [NSMutableArray array];
      for (CALayer *view in expandedViews) {
        if (clearTextLayerOverride(view)) {
          layoutChanged = YES;
          [viewsNeedingRefresh addObject:view];
        }
      }
      for (CALayer *view in unexpandedViews) {
        BOOL viewChanged = clearTextLayerOverride(view);
        viewChanged |= clearOffset(view);
        if (viewChanged) {
          layoutChanged = YES;
          [viewsNeedingRefresh addObject:view];
        }
      }
      if (layoutChanged) {
        refreshChangedViews(viewsNeedingRefresh);
      }
      os_signpost_interval_end(
        log,
        signpostID,
        "ApplyNames",
        "changed=%d spaces=0 refreshed_views=%lu",
        layoutChanged,
        (unsigned long)viewsNeedingRefresh.count
      );
      return;
    }

    int matchingMonitor = -1;
    int matchingMonitorCount = 0;
    for (int i = 0; i < names.count; i++) {
      if (
          names[i].spaces.count == numMonitors &&
          selected >= 0 &&
          selected < names[i].spaces.count &&
          [names[i].spaces[selected][@"selected"] boolValue]
          ) {
        matchingMonitor = i;
        matchingMonitorCount += 1;
      }
    }
    if (matchingMonitorCount == 1) {
      monitorIndex = matchingMonitor;
    } else {
      NSString *displayUUID = [self sre_displayUUIDForFrame:arg1];
      if (displayUUID != nil) {
        for (int i = 0; i < names.count; i++) {
          if ([names[i].displayUUID isEqualToString:displayUUID]) {
            monitorIndex = i;
          }
        }
      }
    }
    monitorIndex = monitorIndex % names.count;
    NSUInteger processedSpaceCount = names[monitorIndex].spaces.count;

    BOOL layoutChanged = NO;
    NSMutableArray<CALayer *> *viewsNeedingRefresh = [NSMutableArray array];
    double unexpandedOffset = 0;
    for (int i = 0; i < names[monitorIndex].spaces.count; i++) {
      NSDictionary *space = names[monitorIndex].spaces[i];
      if ([space[@"named"] boolValue]) {
        NSString *name = space[@"name"] ?: @"";
        if (i < expandedViews.count) {
          double textSize = name.length == 0 ? 0.0 : getTextSize(expandedViews[i], name);
          if (overrideTextLayer(
            expandedViews[i],
            name,
            MIN(textSize, expandedViews[i].frame.size.width),
            @"expanded"
          )) {
            layoutChanged = YES;
            [viewsNeedingRefresh addObject:expandedViews[i]];
          }
        }
        if (i < unexpandedViews.count) {
          double textSize = name.length == 0 ? 0.0 : getTextSize(unexpandedViews[i], name);
          BOOL viewChanged = overrideTextLayer(
            unexpandedViews[i],
            name,
            textSize,
            @"unexpanded"
          );
          viewChanged |= setOffset(unexpandedViews[i], unexpandedOffset, false);
          if (viewChanged) {
            layoutChanged = YES;
            [viewsNeedingRefresh addObject:unexpandedViews[i]];
          }
          CATextLayer *unexpandedTextLayer = getTextLayer(unexpandedViews[i]);
          double unexpandedWidth = unexpandedTextLayer != nil
            ? unexpandedTextLayer.bounds.size.width
            : 0.0;
          unexpandedOffset += (textSize - unexpandedWidth);
        }
      } else {
        if (i < expandedViews.count) {
          if (clearTextLayerOverride(expandedViews[i])) {
            layoutChanged = YES;
            [viewsNeedingRefresh addObject:expandedViews[i]];
          }
        }
        if (i < unexpandedViews.count) {
          BOOL viewChanged = clearTextLayerOverride(unexpandedViews[i]);
          viewChanged |= setOffset(unexpandedViews[i], unexpandedOffset, false);
          if (viewChanged) {
            layoutChanged = YES;
            [viewsNeedingRefresh addObject:unexpandedViews[i]];
          }
        }
      }
    }

    for (int i = 0; i < names[monitorIndex].spaces.count; i++) {
      if (i < unexpandedViews.count) {
        if (setOffset(unexpandedViews[i], -unexpandedOffset/2, true)) {
          layoutChanged = YES;
          if (![viewsNeedingRefresh containsObject:unexpandedViews[i]]) {
            [viewsNeedingRefresh addObject:unexpandedViews[i]];
          }
        }
      }
    }

    monitorIndex += 1;

    if (layoutChanged) {
      refreshChangedViews(viewsNeedingRefresh);
    }
    static BOOL dockHookReported = NO;
    if (!dockHookReported) {
      dockHookReported = YES;
      writePluginStatus(YES);
    }
    os_signpost_interval_end(
      log,
      signpostID,
      "ApplyNames",
      "changed=%d spaces=%lu refreshed_views=%lu",
      layoutChanged,
      (unsigned long)processedSpaceCount,
      (unsigned long)viewsNeedingRefresh.count
    );
  }
}

- (BOOL)sre_isDesktopSwitcherFrame:(CGRect)rect {
  if (rect.origin.x != 0) {
    return false;
  }
  if (self.superlayer.class != [CALayer class]) {
    return false;
  }

  CGDirectDisplayID displayArray[kMaxDisplays];
  uint32_t displayCount;
  CGGetActiveDisplayList(kMaxDisplays, displayArray, &displayCount);

  for (int i = 0; i < displayCount; i++) {
    if (CGDisplayPixelsWide(displayArray[i]) == rect.size.width) {
      return true;
    }
  }

  return false;
}

- (NSString *)sre_displayUUIDForFrame:(CGRect)rect {
  CGDirectDisplayID displayArray[kMaxDisplays];
  uint32_t displayCount;
  CGGetActiveDisplayList(kMaxDisplays, displayArray, &displayCount);

  CGDirectDisplayID matchingScreen = 0;
  for (int i = 0; i < displayCount; i++) {
    if (CGDisplayPixelsWide(displayArray[i]) == rect.size.width) {
      if (matchingScreen != 0) {
        return nil;
      } else {
        matchingScreen = displayArray[i];
      }
    }
  }
  if (matchingScreen == 0) {
    return nil;
  }
  CFUUIDRef screenUuid = CGDisplayCreateUUIDFromDisplayID(matchingScreen);
  if (screenUuid == nil) {
    return nil;
  }
  CFStringRef uuid = CFUUIDCreateString(nil, screenUuid);
  CFRelease(screenUuid);
  return [(__bridge NSString *)uuid autorelease];
}

@end