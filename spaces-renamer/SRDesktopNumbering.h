#import <Foundation/Foundation.h>
#import "SRMonitors.h"

// How WindowManager numbers one display's desktops. It holds one rule per release, but the rule
// follows the displays' Spaces setting, so it is read from the labels it actually drew.
typedef NS_ENUM(NSInteger, SRDesktopNumbering) {
  SRDesktopNumberingUnknown = 0,  // no evidence yet: the caller must not guess
  SRDesktopNumberingPerDisplay,   // every display counts from 1
  SRDesktopNumberingAcross,       // later displays continue the previous ones' numbers
};

// The desktop number WindowManager put in a label ("Desktop 3" -> 3). A display with a single
// desktop is labelled with the bare word desktopWord (-> 1); a full-screen app space carries the
// app name and has no number (-> 0).
NSInteger SRDesktopNumberFromTitle(NSString *title, NSString *desktopWord);

// The numbering of one display. labelNumbers are the desktop numbers currently drawn on that
// display, which are the only evidence available: spansDisplays is the displays' Spaces setting,
// and WindowManager may still number across displays that do not share Spaces.
SRDesktopNumbering SRDesktopNumberingForMonitor(NSArray<Monitor *> *monitors, Monitor *monitor,
                                                BOOL spansDisplays,
                                                NSArray<NSNumber *> *labelNumbers);

// The space the desktop numbered number refers to under numbering, or nil when out of range.
NSDictionary *SRSpaceForDesktopNumber(NSArray<Monitor *> *monitors, Monitor *monitor,
                                      NSInteger number, SRDesktopNumbering numbering);

// Whether any numbering still consistent with the evidence names the desktop numbered number,
// i.e. whether hiding its label would hide a name.
BOOL SRDesktopNumberHasName(NSArray<Monitor *> *monitors, Monitor *monitor, NSInteger number);

// The same, for a label whose display is not attached yet.
BOOL SRAnyDisplayNumberHasName(NSArray<Monitor *> *monitors, NSInteger number);
