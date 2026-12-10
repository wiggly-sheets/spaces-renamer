#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <dispatch/dispatch.h>
#import <os/log.h>

#import "SRMonitors.h"
#import "SRDesktopNumbering.h"

// Internal seam between spacesRenamer.m (host detection, the legacy Dock path, publication) and
// SRSpacesBarHook.m (the macOS 27 Spaces bar). Nothing here is public API.

// `make DEBUG=1` compiles verbose tracing of the layer tree into the unified log:
//   log stream --predicate 'subsystem == "com.wiggly-sheets.spaces-renamer"'
#ifdef SR_DEBUG
static inline os_log_t SRHookLogger(void) {
  static os_log_t logger;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    logger = os_log_create("com.wiggly-sheets.spaces-renamer", "hook");
  });
  return logger;
}
#define SRLog(fmt, ...) os_log(SRHookLogger(), fmt, ##__VA_ARGS__)
#else
#define SRLog(fmt, ...) do {} while (0)
#endif

// Layer names in the Spaces bar WindowManager draws.
extern NSString *const kSpacesBarLayerName;
extern NSString *const kSpacesBarContainerLayerName;
extern NSString *const kSpacesBarLabelLayerName;

// Associated-object keys both halves use: the title WindowManager wants, the custom name applied
// on top of it, and the holder opacity saved while a label is hidden.
extern char ORIGINAL_STRING;
extern char OVERRIDDEN_STRING;
extern char HIDDEN_OPACITY;
extern char PENDING_APPLY;

BOOL isSpacesBarHost(void);
void srAssign(id object, void *key, id value);
void writePluginStatus(BOOL hookFired);

// One read of the published names and layout, shared by every label of a pass. Each pass used to
// re-parse the whole layout for every label.
@interface SRHookSnapshot : NSObject
@property (nonatomic, strong) NSArray<Monitor *> *monitors;
@property (nonatomic, assign) BOOL spansDisplays;
+ (instancetype)current;
@end

void SRSpacesBarHookDidLoad(void);
void SRSpacesBarApplyNames(CALayer *bar);
void SRSpacesBarApplyLabel(CATextLayer *label);
void SRSpacesBarApplyAll(void);
void SRSpacesBarRevealLabel(CATextLayer *label);
void SRSpacesBarLearnDesktopWord(NSString *title);
