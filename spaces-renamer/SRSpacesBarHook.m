#import <ctype.h>

#import <Cocoa/Cocoa.h>
#import <notify.h>
#import <objc/runtime.h>

#import "SRDesktopNumbering.h"
#import "SRHookInternal.h"

// =====================================================================================
// macOS 27+: Mission Control's Spaces bar is drawn by WindowManager, not Dock.
//
// Layer tree (per display):
//   CALayer (root, CAContext bound to one display)
//     CALayer "SpacesBar" (delegate WindowManagerAgent.SpacesBarLayerController)
//       WindowManagerAgent.SpacesBarPreviewContainerLayer "SpacesBarPreviewContainerLayer" ×N
//         CALayer
//           WindowManagerAgent.TextLayer "PreviewLabel"   (CATextLayer, string "Desktop N")
//       CALayer "SpacesBarAddSpaceButton", "Material", "Shadow", ...
// The bar receives -setBounds: on every layout pass and -layoutSublayers once per show.
// =====================================================================================

NSString *const kSpacesBarLayerName = @"SpacesBar";
NSString *const kSpacesBarContainerLayerName = @"SpacesBarPreviewContainerLayer";
NSString *const kSpacesBarLabelLayerName = @"PreviewLabel";
static NSString *const kSpacesBarLabelSelectionLayerName = @"SpacesBarPreviewLabelSelection";
static const CGFloat kSpacesBarLabelPillPadding = 10;  // selection pill extends this far past the label
static const CGFloat kSpacesBarLabelMargin = 10;       // keep the label inside the container

// Labels and bars seen so far, so a name change can be applied without waiting for WindowManager
// to retitle them.
static NSHashTable<CATextLayer *> *knownLabels;
static NSHashTable<CALayer *> *knownBars;

// Posted by the app after it publishes names.
static const char *kNamesChangedNotification = "com.wiggly-sheets.spaces-renamer.names-changed";

// The display a layer is shown on: WindowManager binds each root layer to a CAContext whose
// (private) displayId is the CGDirectDisplayID. Returns nil while the context is not attached.
static NSString *displayUUIDForLayer(CALayer *layer) {
  CALayer *root = layer;
  while (root.superlayer) {
    root = root.superlayer;
  }
  if (![root respondsToSelector:@selector(context)]) {
    return nil;
  }
  id context = [root performSelector:@selector(context)];
  NSNumber *displayID = nil;
  @try {
    displayID = [context valueForKey:@"displayId"];
  } @catch (NSException *ignored) {
    return nil;
  }
  if (![displayID isKindOfClass:[NSNumber class]] || displayID.unsignedIntValue == 0) {
    return nil;
  }
  CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(displayID.unsignedIntValue);
  if (!uuid) {
    return nil;
  }
  NSString *string = (NSString *)CFUUIDCreateString(kCFAllocatorDefault, uuid);
  CFRelease(uuid);
  return [string autorelease];
}

// The display a label is drawn on. Probed per pass rather than cached: a cached display would
// go stale when Mission Control moves the label, and retaining a container from its label would
// keep the pair alive after WindowManager discards them.
static NSString *displayUUIDForLabel(CATextLayer *label) {
  CALayer *container = label.superlayer.superlayer;
  return container ? displayUUIDForLayer(container) : nil;
}

// The names entry for a display. CGSCopyManagedDisplaySpaces reports the display either by
// UUID or as "Main" (the main display); accept both spellings.
static Monitor *monitorForDisplayUUID(NSArray<Monitor *> *names, NSString *displayUUID) {
#if DEBUG
  dispatch_assert_queue(dispatch_get_main_queue());
#endif
  if (!displayUUID) {
    return nil;
  }
  // CGMainDisplayID is constant for the life of the process, so its UUID is computed once;
  // the CFCreate result is kept for that lifetime rather than autoreleased.
  // Every caller runs on the main queue/thread (the swizzled CALayer paths and the notify
  // block dispatched to the main queue), so the unsynchronized static below is safe.
  // Retry-on-nil is deliberate: CGDisplayCreateUUIDFromDisplayID can fail transiently, and
  // dispatch_once would cache that failure for the life of the process. Do not convert this
  // to dispatch_once.
  static NSString *mainUUID = nil;
  if (mainUUID == nil) {
    CFUUIDRef main = CGDisplayCreateUUIDFromDisplayID(CGMainDisplayID());
    if (main) {
      mainUUID = (NSString *)CFUUIDCreateString(kCFAllocatorDefault, main);
      CFRelease(main);
    }
  }
  for (Monitor *monitor in names) {
    if ([monitor.displayUUID isEqualToString:displayUUID]) {
      return monitor;
    }
    if ([monitor.displayUUID isEqualToString:@"Main"] && [mainUUID isEqualToString:displayUUID]) {
      return monitor;
    }
  }
  return nil;
}

// WindowManager sizes the label, its holder and the selection pill for its own "Desktop N"
// string and centers the holder in the container; a custom name needs the same geometry
// recomputed for its own width, capped at the container width.
//
//   container (190×129)
//     CALayer holder {x, 105, w, 24}            centered: x = (190 - w) / 2
//       CALayer "SpacesBarPreviewLabelSelection" {-10, 0, w + 20, 24}   (only when selected)
//       TextLayer "PreviewLabel" {0, 4, w, 17}  truncationMode=end, alignment=center
static void fitSpacesBarLabel(CATextLayer *label, CALayer *container) {
  CALayer *holder = label.superlayer;
  if (!holder || holder.superlayer != container) {
    return;
  }
  CGFloat maxWidth = container.bounds.size.width - 2 * kSpacesBarLabelMargin;
  BOOL blank = [label.string isKindOfClass:[NSString class]] && [(NSString *)label.string length] == 0;
  CGFloat width = blank ? 0 : MIN(ceil([label preferredFrameSize].width), maxWidth);
  if (fabs(width - label.bounds.size.width) < 0.5) {
    return;
  }
  CGRect holderFrame = holder.frame;
  holderFrame.origin.x = floor((container.bounds.size.width - width) / 2);
  holderFrame.size.width = width;
  holder.frame = holderFrame;
  CGRect labelFrame = label.frame;
  labelFrame.origin.x = 0;
  labelFrame.size.width = width;
  label.frame = labelFrame;
  for (CALayer *sibling in holder.sublayers) {
    if ([sibling.name isEqualToString:kSpacesBarLabelSelectionLayerName]) {
      CGRect pill = sibling.frame;
      pill.origin.x = -kSpacesBarLabelPillPadding;
      pill.size.width = width + 2 * kSpacesBarLabelPillPadding;
      sibling.frame = pill;
    }
  }
}

static CATextLayer *findLabelLayer(CALayer *layer) {
  if ([layer.name isEqualToString:kSpacesBarLabelLayerName] && [layer isKindOfClass:[CATextLayer class]]) {
    return (CATextLayer *)layer;
  }
  for (CALayer *sublayer in layer.sublayers) {
    CATextLayer *found = findLabelLayer(sublayer);
    if (found) {
      return found;
    }
  }
  return nil;
}

// The localized word WindowManager uses for a desktop ("Desktop", "Schreibtisch", ...), learned
// from the first numbered title seen so the unnumbered single-desktop title can be told apart
// from a full-screen app's name. English until something is learned.
static NSString *desktopWord = @"Desktop";

void SRSpacesBarLearnDesktopWord(NSString *title) {
  NSUInteger end = title.length;
  while (end > 0) {
    unichar ch = [title characterAtIndex:end - 1];
    if (ch >= 128 || !isdigit(ch)) {
      break;
    }
    end--;
  }
  if (end == title.length || end == 0) {
    return;
  }
  NSString *word = [[title substringToIndex:end] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  if (word.length && ![word isEqualToString:desktopWord]) {
    [desktopWord release];
    desktopWord = [word copy];
  }
}

// WindowManager draws a container before its display is known and fades from that drawing into
// the bar, which would flash its own "Desktop N" first. Hide the holder until the answer is known,
// then restore its own opacity.
static void hideHolder(CALayer *holder, BOOL hide) {
  if (!holder) {
    return;
  }
  NSNumber *opacity = objc_getAssociatedObject(holder, &HIDDEN_OPACITY);
  if (hide == (opacity != nil)) {
    return;
  }
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (hide) {
    srAssign(holder, &HIDDEN_OPACITY, @(holder.opacity));
    holder.opacity = 0;
  } else {
    holder.opacity = opacity.floatValue;
    srAssign(holder, &HIDDEN_OPACITY, nil);
  }
  [CATransaction commit];
}

// The desktop numbers currently drawn, grouped by display: the numbering of a display is read
// from every label shown on it, never from a remembered guess.
static NSDictionary<NSString *, NSArray<NSNumber *> *> *numbersByDisplay(NSArray<CATextLayer *> *labels) {
  NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *byDisplay = [NSMutableDictionary dictionary];
  for (CATextLayer *label in labels) {
    NSString *displayUUID = displayUUIDForLabel(label);
    if (displayUUID == nil) {
      continue;
    }
    id original = objc_getAssociatedObject(label, &ORIGINAL_STRING);
    NSInteger number = [original isKindOfClass:[NSString class]]
      ? SRDesktopNumberFromTitle(original, desktopWord)
      : 0;
    if (number <= 0) {
      continue;
    }
    NSMutableArray<NSNumber *> *numbers = byDisplay[displayUUID];
    if (numbers == nil) {
      numbers = [NSMutableArray array];
      byDisplay[displayUUID] = numbers;
    }
    [numbers addObject:@(number)];
  }
  return byDisplay;
}

// Applies the custom name to one "PreviewLabel". The label sits in a per-space container,
// which is either a child of the collapsed bar (pointer away from the top edge) or the root of
// its own window when Mission Control opens with the bar expanded (pointer at the top edge);
// the display comes from the container's root context either way.
// Returns whether it reached a definitive decision. NO means the label's container, its display
// or its numbering is not known yet, so the caller should try again on a later turn rather than
// leave WindowManager's "Desktop N" showing.
static BOOL applySpacesBarLabel(CATextLayer *label, SRHookSnapshot *snapshot,
                                NSDictionary<NSString *, NSArray<NSNumber *> *> *numbers) {
  if (!isSpacesBarHost()) {
    return YES;  // another process's text layer; never apply the hook there
  }
  CALayer *container = label.superlayer.superlayer;
  if (![container.name isEqualToString:kSpacesBarContainerLayerName]) {
    return NO;  // label not yet attached to its per-space container
  }

  id original = objc_getAssociatedObject(label, &ORIGINAL_STRING);
  NSInteger number = [original isKindOfClass:[NSString class]]
    ? SRDesktopNumberFromTitle(original, desktopWord)
    : 0;
  Monitor *monitor = nil;
  NSDictionary *space = nil;
  BOOL resolved = YES;
  BOOL hide = NO;

  if (snapshot.monitors.count == 0) {
    // No snapshot published yet: retry on a later pass (bounded, then unhide) without
    // clearing a previously applied override or touching the label's own title.
    resolved = NO;
    hide = NO;
  } else if (number == 0) {
    // Full-screen app label (no desktop number), or a title not seen yet: nothing to rename.
  } else if (snapshot.monitors.count > 0) {
    NSString *displayUUID = displayUUIDForLabel(label);
    monitor = monitorForDisplayUUID(snapshot.monitors, displayUUID)
      ?: (snapshot.monitors.count == 1 ? snapshot.monitors[0] : nil);
    NSArray<NSNumber *> *drawn = displayUUID != nil ? numbers[displayUUID] : nil;
    SRDesktopNumbering numbering = SRDesktopNumberingForMonitor(
      snapshot.monitors, monitor, snapshot.spansDisplays, drawn ?: @[]
    );
    if (numbering == SRDesktopNumberingUnknown) {
      // The display or its numbering is not known yet. Retry, and hide a label that will be
      // renamed so it never flashes WindowManager's "Desktop N"; a label with no name at this
      // number keeps its own title.
      resolved = NO;
      hide = monitor
        ? SRDesktopNumberHasName(snapshot.monitors, monitor, number)
        : SRAnyDisplayNumberHasName(snapshot.monitors, number);
      SRLog("label %{public}@ on unknown display %{public}@", original, displayUUID);
    } else {
      space = SRSpaceForDesktopNumber(snapshot.monitors, monitor, number, numbering);
      static BOOL hookReported = NO;
      if (!hookReported) {
        hookReported = YES;
        writePluginStatus(YES);
      }
    }
  }

  // The only place this path changes visibility, so no branch can strand a hidden label.
  hideHolder(label.superlayer, hide);
  if (!resolved) {
    return NO;
  }

  if (![space[@"named"] boolValue]) {
    // Names are read fresh on every pass, so a cleared name must also clear the override;
    // WindowManager keeps re-applying its own title on its own.
    srAssign(label, &OVERRIDDEN_STRING, nil);
    return YES;
  }
  NSString *name = space[@"name"] ?: @"";
  srAssign(label, &OVERRIDDEN_STRING, name);
  if (![label.string isEqual:name]) {
    // Swap the text without the implicit cross-fade WindowManager would animate.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    label.string = name;
    [CATransaction commit];
  }
  fitSpacesBarLabel(label, container);
  SRLog("display %{public}@ %{public}@ -> %{public}@ (label %{public}@)",
        monitor.displayUUID, original, label.string, NSStringFromRect(label.frame));
  return YES;
}

// Re-attempts applySpacesBarLabel over the next frames until it resolves, so the custom name
// appears on the first painted frame it can. WindowManager sets the title before the label's
// container and display context are attached; a single deferred pass often runs too early and
// then nothing retries until WindowManager repaints ~1s later, which is the visible flash of
// "Desktop N". Retries are spaced in real time (not back-to-back main-queue hops, which would
// all fire before the tree is ready) and bounded so a genuinely unnamed label stops quickly.
static const int kApplyRetryAttempts = 60;      // ~1s at kApplyRetryInterval
static const double kApplyRetryInterval = 1.0 / 60.0;

static void scheduleApplyRetry(CATextLayer *label, int remaining);

// Applies one label with evidence from every label seen so far: WindowManager titles the whole
// bar in a pass, so the numbers drawn on a display say how that display is numbered.
static BOOL applySingleLabel(CATextLayer *label) {
  if (knownLabels != nil) {
    [knownLabels addObject:label];
  }
  NSArray<CATextLayer *> *labels = knownLabels != nil ? knownLabels.allObjects : @[label];
  SRHookSnapshot *snapshot = [SRHookSnapshot current];
  return applySpacesBarLabel(label, snapshot, numbersByDisplay(labels));
}

static void scheduleApplyRetry(CATextLayer *label, int remaining) {
  if (remaining <= 0) {
    hideHolder(label.superlayer, NO);  // give up: never leave a label hidden
    return;
  }
  if (objc_getAssociatedObject(label, &PENDING_APPLY)) {
    return;  // a retry chain is already in flight for this label
  }
  srAssign(label, &PENDING_APPLY, @YES);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kApplyRetryInterval * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
    srAssign(label, &PENDING_APPLY, nil);
    if (!applySingleLabel(label)) {
      scheduleApplyRetry(label, remaining - 1);
    }
  });
}

void SRSpacesBarApplyLabel(CATextLayer *label) {
  if (!applySingleLabel(label)) {
    scheduleApplyRetry(label, kApplyRetryAttempts);
  }
}

void SRSpacesBarRevealLabel(CATextLayer *label) {
  hideHolder(label.superlayer, NO);
}

// Applies the names to every container currently attached to the collapsed bar, once per pass.
void SRSpacesBarApplyNames(CALayer *bar) {
  if (!isSpacesBarHost()) {
    return;
  }
  if (knownBars != nil) {
    [knownBars addObject:bar];
  }
  NSMutableArray<CATextLayer *> *labels = [NSMutableArray array];
  for (CALayer *sublayer in bar.sublayers) {
    if (![sublayer.name isEqualToString:kSpacesBarContainerLayerName]) {
      continue;
    }
    CATextLayer *label = findLabelLayer(sublayer);
    if (label != nil) {
      if (knownLabels != nil) {
        [knownLabels addObject:label];
      }
      [labels addObject:label];
    }
  }
  if (labels.count == 0) {
    return;
  }
  SRHookSnapshot *snapshot = [SRHookSnapshot current];
  NSDictionary<NSString *, NSArray<NSNumber *> *> *numbers = numbersByDisplay(labels);
  for (CATextLayer *label in labels) {
    if (!applySpacesBarLabel(label, snapshot, numbers)) {
      scheduleApplyRetry(label, kApplyRetryAttempts);
    }
  }
}

// The app published new names: refresh the visible bar now instead of waiting for WindowManager
// to retitle it. Every label is applied exactly once, whether it was reached through its bar or
// through the labels seen so far. Labels that cannot resolve yet retry; every known bar is laid
// out again because a name change can change the widths and the row centering.
void SRSpacesBarApplyAll(void) {
  if (!isSpacesBarHost()) {
    return;
  }
  NSHashTable<CATextLayer *> *seen = [NSHashTable hashTableWithOptions:
    NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality];
  NSMutableArray<CATextLayer *> *labels = [NSMutableArray array];
  for (CALayer *bar in knownBars.allObjects) {
    for (CALayer *sublayer in bar.sublayers) {
      if (![sublayer.name isEqualToString:kSpacesBarContainerLayerName]) {
        continue;
      }
      CATextLayer *label = findLabelLayer(sublayer);
      if (label == nil || [seen containsObject:label]) {
        continue;
      }
      [seen addObject:label];
      [labels addObject:label];
    }
  }
  for (CATextLayer *label in knownLabels.allObjects) {
    if ([seen containsObject:label]) {
      continue;
    }
    [seen addObject:label];
    [labels addObject:label];
  }
  if (labels.count == 0) {
    return;
  }
  SRHookSnapshot *snapshot = [SRHookSnapshot current];
  NSDictionary<NSString *, NSArray<NSNumber *> *> *numbers = numbersByDisplay(labels);
  for (CATextLayer *label in labels) {
    if (!applySpacesBarLabel(label, snapshot, numbers)) {
      scheduleApplyRetry(label, kApplyRetryAttempts);
    }
  }
}

void SRSpacesBarHookDidLoad(void) {
  knownLabels = [[NSHashTable weakObjectsHashTable] retain];
  knownBars = [[NSHashTable weakObjectsHashTable] retain];
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    // notify_register_dispatch keeps the token for the life of the process, so it lives as long
    // as the registration.
    static int token = 0;
    notify_register_dispatch(kNamesChangedNotification, &token, dispatch_get_main_queue(),
                             ^(int unused) { SRSpacesBarApplyAll(); });
  });
}
