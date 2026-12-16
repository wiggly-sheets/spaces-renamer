#define SPACES_RENAMER_TESTING 1

#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>
#import <Cocoa/Cocoa.h>
#import <notify.h>

// Integration test for the macOS 27 Spaces-bar hook in SRSpacesBarHook.m.
//
// This file installs the real ZKSwizzle hooks (ZKSwizzle.m is imported below,
// so ZKSwizzle.h emits its real macros) and drives the actual CALayer hot
// path: -setBounds: and -layoutSublayers on a fake SpacesBar layer tree, with
// a names/monitors snapshot published to a throwaway preference domain. The
// swizzle-install idempotency is asserted separately.
//
// Safety: only layers named "SpacesBar" trigger applySpacesBarNames, and the
// dangerous sre_applySpaceNamesForFrame prefilter in -setFrame: requires a
// frame whose width matches an active display. The tree is built with
// zero-sized frames and the bar's geometry is driven through -setBounds:,
// so no QuartzCore-internal layer reaches that path.

@interface ECTextLayer : CATextLayer @end
@implementation ECTextLayer @end

#import "../ZKSwizzle.m"
#import "../spacesRenamer.m"

static void require(BOOL condition, NSString *message) {
  if (!condition) {
    fprintf(stderr, "FAIL: %s\n", message.UTF8String);
    exit(1);
  }
}

// SpacesBar -> SpacesBarPreviewContainerLayer -> holder -> PreviewLabel.
static CALayer *buildSpacesBar(CATextLayer **labelOut) {
  CALayer *bar = [CALayer layer];
  bar.name = kSpacesBarLayerName;

  CALayer *container = [CALayer layer];
  container.name = kSpacesBarContainerLayerName;

  CALayer *holder = [CALayer layer];

  CATextLayer *label = [CATextLayer layer];
  label.name = kSpacesBarLabelLayerName;
  label.string = @"Desktop 1";

  [holder addSublayer:label];
  [container addSublayer:holder];
  [bar addSublayer:container];

  *labelOut = label;
  return bar;
}

static void publishNamesWithName(NSString *name) {
  NSString *domain = testDomain();
  NSDictionary *names = @{ @"space-uuid-1": name };
  CFPreferencesSetAppValue((CFStringRef)kNamesKey, (CFPropertyListRef)names, (CFStringRef)domain);
  CFPreferencesAppSynchronize((CFStringRef)domain);
}

static void publishNamesSnapshot(void) {
  NSString *domain = testDomain();
  NSArray *monitors = @[@{
    @"Display Identifier": @"Main",
    @"Current Space": @{ @"uuid": @"space-uuid-1" },
    @"Spaces": @[@{ @"uuid": @"space-uuid-1", @"type": @0 }]
  }];
  CFPreferencesSetAppValue((CFStringRef)kMonitorsKey, (CFPropertyListRef)monitors, (CFStringRef)domain);
  publishNamesWithName(@"Code");
}

// applySpacesBarLabel learns the desktop number from ORIGINAL_STRING, which
// the CATextLayer setString: swizzle normally sets. Mimic that here so the
// test does not depend on the setString: path.
static void rememberDesktopTitle(CATextLayer *label, NSString *title) {
  srAssign(label, &ORIGINAL_STRING, title);
}

static void testSetBoundsPublishesSpacesBarNames(void) {
  CATextLayer *label = nil;
  CALayer *bar = buildSpacesBar(&label);
  publishNamesSnapshot();
  rememberDesktopTitle(label, @"Desktop 1");

  // Drive the real CALayer setBounds: swizzle; it calls applySpacesBarNames
  // on the bar, which applies the custom name to PreviewLabel.
  [bar setBounds: NSMakeRect(0, 0, 1920, 1080)];
  require([label.string isEqual:@"Code"],
          @"setBounds: on the Spaces bar should publish the custom Space name on PreviewLabel");

  NSDictionary *marker = (NSDictionary *)CFPreferencesCopyAppValue(
      CFSTR("SpacesRenamerPlugin"), (CFStringRef)testDomain());
  require([marker isKindOfClass:[NSDictionary class]],
          @"a successful hook pass should write the SpacesRenamerPlugin status marker");
  require(marker[@"FirstHookAt"] != nil,
          @"the status marker should record the first hook pass");
  [marker release];

  // A second layout pass must not crash or invert the swizzle.
  [bar setBounds: NSMakeRect(0, 0, 1920, 1080)];
  require([label.string isEqual:@"Code"],
          @"a second setBounds: pass must keep the custom name");
}

static void testBlankNameHidesTitleAndDistinguishesAbsence(void) {
  CATextLayer *label = nil;
  CALayer *bar = buildSpacesBar(&label);
  publishNamesSnapshot();
  publishNamesWithName(@"");
  rememberDesktopTitle(label, @"Desktop 1");

  [bar setBounds: NSMakeRect(0, 0, 1920, 1080)];
  require([label.string isKindOfClass:[NSString class]] && [(NSString *)label.string length] == 0,
          @"an explicit blank name should hide the Spaces bar title");
  require(fabs(label.frame.size.width) < 0.5,
          @"a blank title should collapse the label width");
  require(fabs(label.superlayer.frame.size.width) < 0.5,
          @"a blank title should collapse the holder width");

  NSArray *raw = @[@{
    @"Display Identifier": @"Main",
    @"Current Space": @{ @"uuid": @"space-uuid-1" },
    @"Spaces": @[@{ @"uuid": @"space-uuid-1", @"type": @0 }]
  }];
  NSArray<Monitor *> *blankMonitors = parseMonitorsFromRaw(@{ @"space-uuid-1": @"" }, raw);
  require([blankMonitors[0].spaces[0][@"named"] boolValue],
          @"an explicit empty string must parse as named");
  require([blankMonitors[0].spaces[0][@"name"] isEqual:@""],
          @"an explicit empty string must keep its blank name");
  require(SRDesktopNumberHasName(blankMonitors, blankMonitors[0], 1),
          @"an explicit blank name still counts as a named desktop");

  NSArray<Monitor *> *unnamedMonitors = parseMonitorsFromRaw(@{}, raw);
  require(![unnamedMonitors[0].spaces[0][@"named"] boolValue],
          @"a missing name must parse as unnamed");
}

static void testLayoutSublayersPublishesSpacesBarNames(void) {
  CATextLayer *label = nil;
  CALayer *bar = buildSpacesBar(&label);
  publishNamesSnapshot();
  rememberDesktopTitle(label, @"Desktop 1");

  [bar layoutSublayers];
  require([label.string isEqual:@"Code"],
          @"layoutSublayers on the Spaces bar should publish the custom Space name");
}

static void testReSwizzlingSameSourceIsIdempotent(void) {
  Class src = NSClassFromString(@"_SRCALayer");
  require(src != nil, @"the _SRCALayer swizzle source class must exist");

  // _SRCALayer was already swizzled into CALayer at class load; re-swizzling
  // the same source must return YES without re-installing or inverting.
  BOOL ok = _ZKSwizzle(src, [CALayer class]);
  require(ok, @"re-swizzling the same source class must return YES idempotently");

  CATextLayer *label = nil;
  CALayer *bar = buildSpacesBar(&label);
  publishNamesSnapshot();
  rememberDesktopTitle(label, @"Desktop 1");
  [bar setBounds: NSMakeRect(0, 0, 1920, 1080)];
  require([label.string isEqual:@"Code"],
          @"after a re-swizzle the custom name must still be published");
}

// The app publishes new names and posts the names-changed notification; the hook registered
// for it in SRSpacesBarHookDidLoad must refresh the visible label without waiting for
// WindowManager to repaint. Guards the notify registration/queue/table wiring: if it breaks,
// labels keep showing stale names in Mission Control. The notification name is static to
// SRSpacesBarHook.m, so the literal is repeated here.
static void testNotifyRefreshesVisibleLabels(void) {
  SRSpacesBarHookDidLoad();

  CATextLayer *label = nil;
  CALayer *bar = buildSpacesBar(&label);
  publishNamesSnapshot();
  rememberDesktopTitle(label, @"Desktop 1");

  [bar setBounds: NSMakeRect(0, 0, 1920, 1080)];
  require([label.string isEqual:@"Code"],
          @"setBounds: should publish Code before the notify refresh");

  // Reset the visible title. The CATextLayer setString: swizzle intercepts this and
  // re-applies the still-published "Code", which is exactly the stale state the notify
  // path must refresh; ORIGINAL_STRING stays "Desktop 1" either way.
  label.string = @"Desktop 1";
  require([label.string isEqual:@"Code"],
          @"before the notify the label must still show the stale name");

  // The detached setString: in buildSpacesBar queued a pending apply retry, and a
  // successful synchronous pass never clears it — only the retry block does, before
  // re-applying. Drain it while the old snapshot is still published: if any retry
  // were still in flight after this point it could read the fresh "Renamed" snapshot
  // during the drain below and mask a broken notify path.
  NSDate *pendingDeadline = [NSDate dateWithTimeIntervalSinceNow:1.0];
  while (objc_getAssociatedObject(label, &PENDING_APPLY) != nil
         && [[NSDate date] compare:pendingDeadline] == NSOrderedAscending) {
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
  }
  require(objc_getAssociatedObject(label, &PENDING_APPLY) == nil,
          @"a pending apply retry must drain before the notify is posted, or the refresh proves nothing");
  require([label.string isEqual:@"Code"],
          @"draining the pending retry with the old snapshot must leave the stale Code label unchanged");

  publishNamesWithName(@"Renamed");
  int notifyStatus = notify_post("com.wiggly-sheets.spaces-renamer.names-changed");
  if (notifyStatus != NOTIFY_STATUS_OK) {
    // notifyd is unreachable outside a host login session (sandboxed or daemonized
    // processes): registration and delivery cannot work, so the refresh assertion is
    // skipped rather than reported as a product failure.
    NSLog(@"SKIP: notifyd unavailable (%d), the names-changed refresh cannot be exercised", notifyStatus);
    return;
  }

  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2.0];
  while (![label.string isEqual:@"Renamed"]
         && [[NSDate date] compare:deadline] == NSOrderedAscending) {
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
  }
  require([label.string isEqual:@"Renamed"],
          @"notify_post should refresh the visible label to the newly published name");
}

// Two displays of two desktops each: a1 a2 on the first, b1 b2 on the second.
static NSArray<Monitor *> *twoDisplayMonitors(void) {
  NSArray *raw = @[
    @{ @"Display Identifier": @"Main",
       @"Current Space": @{ @"uuid": @"a1" },
       @"Spaces": @[ @{ @"uuid": @"a1", @"type": @0 }, @{ @"uuid": @"a2", @"type": @0 } ] },
    @{ @"Display Identifier": @"Second",
       @"Current Space": @{ @"uuid": @"b1" },
       @"Spaces": @[ @{ @"uuid": @"b1", @"type": @0 }, @{ @"uuid": @"b2", @"type": @0 } ] }
  ];
  NSDictionary *names = @{ @"a1": @"A1", @"a2": @"A2", @"b1": @"B1", @"b2": @"B2" };
  return parseMonitorsFromRaw(names, raw);
}

// A display whose first desktop sits behind a full-screen app space: a full-screen space has
// another type and must not be counted as a desktop.
static NSArray<Monitor *> *appSpaceMonitors(void) {
  NSArray *raw = @[
    @{ @"Display Identifier": @"Main",
       @"Current Space": @{ @"uuid": @"a1" },
       @"Spaces": @[ @{ @"uuid": @"a1", @"type": @0 },
                     @{ @"uuid": @"app", @"type": @4 },
                     @{ @"uuid": @"a2", @"type": @0 } ] }
  ];
  NSDictionary *names = @{ @"a1": @"A1", @"app": @"Safari", @"a2": @"A2" };
  return parseMonitorsFromRaw(names, raw);
}

static void testDesktopNumbering(void) {
  NSArray<Monitor *> *monitors = twoDisplayMonitors();
  require(monitors.count == 2, @"the fixture must parse two displays");
  Monitor *first = monitors[0];
  Monitor *second = monitors[1];

  // Shared Spaces: every desktop is numbered across the displays.
  require(SRDesktopNumberingForMonitor(monitors, second, YES, @[]) == SRDesktopNumberingAcross,
          @"spans-displays numbers a later display across");
  NSDictionary *space = SRSpaceForDesktopNumber(monitors, second, 3, SRDesktopNumberingAcross);
  require([space[@"name"] isEqual:@"B1"],
          @"shared Spaces map desktop 3 to the second display's first desktop");
  space = SRSpaceForDesktopNumber(monitors, first, 2, SRDesktopNumberingAcross);
  require([space[@"name"] isEqual:@"A2"],
          @"shared Spaces keep the first display's desktop order");
  // Across numbering is bounded to this display's slice of the shared numbering: the last
  // in-range number still resolves, and a number past it must not name another Space.
  space = SRSpaceForDesktopNumber(monitors, second, 4, SRDesktopNumberingAcross);
  require([space[@"name"] isEqual:@"B2"],
          @"the last in-range across number resolves on the second display");
  require(SRSpaceForDesktopNumber(monitors, second, 5, SRDesktopNumberingAcross) == nil,
          @"a number past this display's across range resolves to nothing");

  // Without spans, "Desktop 1" on a later display proves the desktops restart per display.
  require(SRDesktopNumberingForMonitor(monitors, second, NO, @[ @1, @2 ]) == SRDesktopNumberingPerDisplay,
          @"a label reading Desktop 1 proves per-display numbering");
  space = SRSpaceForDesktopNumber(monitors, second, 2, SRDesktopNumberingPerDisplay);
  require([space[@"name"] isEqual:@"B2"],
          @"per-display numbering keeps each display's own desktops");

  // A number past the display's own desktop count proves numbering continues across.
  require(SRDesktopNumberingForMonitor(monitors, second, NO, @[ @3 ]) == SRDesktopNumberingAcross,
          @"a number past the display's desktop count proves numbering across");
  space = SRSpaceForDesktopNumber(monitors, second, 3, SRDesktopNumberingAcross);
  require([space[@"name"] isEqual:@"B1"],
          @"a number past the second display's count maps across the displays");

  // The first display has no desktops before it, so both readings agree and no evidence is
  // needed. An ambiguous later display must not be guessed, and a label that will be renamed is
  // hidden while it waits.
  require(SRDesktopNumberingForMonitor(monitors, first, NO, @[]) == SRDesktopNumberingPerDisplay,
          @"the first display resolves without label evidence");
  require(SRDesktopNumberingForMonitor(monitors, second, NO, @[ @2 ]) == SRDesktopNumberingUnknown,
          @"an ambiguous later display stays unknown");
  require(SRDesktopNumberHasName(monitors, second, 2),
          @"an unknown numbering still knows desktop 2 carries a name, so its label is hidden");
  require(SRSpaceForDesktopNumber(monitors, second, 2, SRDesktopNumberingUnknown) == nil,
          @"an unknown numbering never resolves to a Space");

  // Out of range: the number the display does not have.
  require(SRSpaceForDesktopNumber(monitors, second, 9, SRDesktopNumberingPerDisplay) == nil,
          @"a nonexistent desktop number resolves to nothing");

  // Full-screen app spaces are not desktops, so they take no number.
  NSArray<Monitor *> *withAppSpace = appSpaceMonitors();
  require(SRDesktopNumberFromTitle(@"Safari", @"Desktop") == 0,
          @"a full-screen app label carries no desktop number");
  space = SRSpaceForDesktopNumber(withAppSpace, withAppSpace[0], 2, SRDesktopNumberingPerDisplay);
  require([space[@"name"] isEqual:@"A2"],
          @"a full-screen app space is not counted as a desktop");

  // The localized word WindowManager draws is learned, so a single-desktop display still reads
  // as desktop 1.
  require(SRDesktopNumberFromTitle(@"Desktop 3", @"Desktop") == 3,
          @"a numbered title reports its number");
  require(SRDesktopNumberFromTitle(@"Desktop", @"Desktop") == 1,
          @"the bare desktop word is desktop 1");
  require(SRDesktopNumberFromTitle(@"Schreibtisch 2", @"Schreibtisch") == 2,
          @"the learned localized word is used");
}

int main(void) {
  @autoreleasepool {
    testSetBoundsPublishesSpacesBarNames();
    testBlankNameHidesTitleAndDistinguishesAbsence();
    testLayoutSublayersPublishesSpacesBarNames();
    testReSwizzlingSameSourceIsIdempotent();
    testNotifyRefreshesVisibleLabels();
    testDesktopNumbering();
    NSLog(@"PASS: Dock hook integration (applySpacesBarNames + swizzle idempotency + desktop numbering + notify refresh)");
  }
  return 0;
}