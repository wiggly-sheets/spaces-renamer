#import <ctype.h>

#import "SRDesktopNumbering.h"

// Desktop-type spaces of a display, in order. Full-screen app spaces have another type.
static NSArray<NSDictionary *> *desktopsOnMonitor(Monitor *monitor) {
  NSMutableArray<NSDictionary *> *desktops = [NSMutableArray arrayWithCapacity:monitor.spaces.count];
  for (NSDictionary *space in monitor.spaces) {
    if ([space[@"type"] integerValue] == 0) {
      [desktops addObject:space];
    }
  }
  return desktops;
}

// The desktops on the displays before this one in the layout: the offset a shared numbering adds.
static NSInteger desktopOffsetForMonitor(NSArray<Monitor *> *monitors, Monitor *monitor) {
  NSInteger offset = 0;
  for (Monitor *candidate in monitors) {
    if (candidate == monitor) {
      break;
    }
    offset += (NSInteger)desktopsOnMonitor(candidate).count;
  }
  return offset;
}

NSInteger SRDesktopNumberFromTitle(NSString *title, NSString *desktopWord) {
  if (title.length == 0) {
    return 0;
  }
  NSUInteger end = title.length, start = end;
  while (start > 0) {
    unichar ch = [title characterAtIndex:start - 1];
    if (ch >= 128 || !isdigit(ch)) {
      break;
    }
    start--;
  }
  if (start < end) {
    return [[title substringFromIndex:start] integerValue];
  }
  return [title isEqualToString:desktopWord] ? 1 : 0;
}

SRDesktopNumbering SRDesktopNumberingForMonitor(NSArray<Monitor *> *monitors, Monitor *monitor,
                                                BOOL spansDisplays,
                                                NSArray<NSNumber *> *labelNumbers) {
  if (monitor == nil) {
    return SRDesktopNumberingUnknown;
  }
  if (spansDisplays) {
    return SRDesktopNumberingAcross;
  }
  // With no desktops before this display both readings agree, so there is nothing to decide and
  // no reason to hold the label back while evidence arrives.
  if (desktopOffsetForMonitor(monitors, monitor) == 0) {
    return SRDesktopNumberingPerDisplay;
  }
  NSInteger count = (NSInteger)desktopsOnMonitor(monitor).count;
  // "Desktop 1" on a later display proves the desktops restart on each display.
  for (NSNumber *number in labelNumbers) {
    if (number.integerValue == 1) {
      return SRDesktopNumberingPerDisplay;
    }
  }
  // A number past the display's own desktop count proves the numbering continues across.
  for (NSNumber *number in labelNumbers) {
    if (number.integerValue > count) {
      return SRDesktopNumberingAcross;
    }
  }
  return SRDesktopNumberingUnknown;
}

NSDictionary *SRSpaceForDesktopNumber(NSArray<Monitor *> *monitors, Monitor *monitor,
                                      NSInteger number, SRDesktopNumbering numbering) {
  if (number <= 0 || monitor == nil) {
    return nil;
  }
  NSArray<NSDictionary *> *spaces;
  if (numbering == SRDesktopNumberingAcross) {
    NSInteger offset = desktopOffsetForMonitor(monitors, monitor);
    NSInteger localCount = (NSInteger)desktopsOnMonitor(monitor).count;
    if (number - 1 < offset || number - 1 >= offset + localCount) {
      return nil;  // outside this display's slice of the shared numbering
    }
    NSMutableArray<NSDictionary *> *all = [NSMutableArray array];
    for (Monitor *candidate in monitors) {
      [all addObjectsFromArray:desktopsOnMonitor(candidate)];
    }
    spaces = all;
  } else if (numbering == SRDesktopNumberingPerDisplay) {
    spaces = desktopsOnMonitor(monitor);
  } else {
    return nil;  // unknown: a guess would rename the wrong Space
  }
  return number <= (NSInteger)spaces.count ? spaces[number - 1] : nil;
}

BOOL SRDesktopNumberHasName(NSArray<Monitor *> *monitors, Monitor *monitor, NSInteger number) {
  NSDictionary *perDisplay = SRSpaceForDesktopNumber(
    monitors, monitor, number, SRDesktopNumberingPerDisplay
  );
  if ([perDisplay[@"named"] boolValue]) {
    return YES;
  }
  NSDictionary *across = SRSpaceForDesktopNumber(monitors, monitor, number, SRDesktopNumberingAcross);
  return [across[@"named"] boolValue];
}

BOOL SRAnyDisplayNumberHasName(NSArray<Monitor *> *monitors, NSInteger number) {
  for (Monitor *monitor in monitors) {
    if (SRDesktopNumberHasName(monitors, monitor, number)) {
      return YES;
    }
  }
  return NO;
}
