#import "SRMonitors.h"

@implementation Monitor
- (void)dealloc {
  [_displayUUID release];
  [_spaces release];
  [super dealloc];
}
@end

NSArray<Monitor *> *parseMonitorsFromRaw(NSDictionary *names, NSArray *monitors) {
  NSMutableArray<Monitor *> *parsedMonitors = [NSMutableArray
    arrayWithCapacity:[monitors count]
  ];
  for (id monitorValue in monitors) {
    if (![monitorValue isKindOfClass:[NSDictionary class]]) {
      return @[];
    }
    NSDictionary *monitorDictionary = monitorValue;

    id spaces = [monitorDictionary objectForKey:@"Spaces"];
    if (![spaces isKindOfClass:[NSArray class]]) {
      return @[];
    }

    id currentSpace = [monitorDictionary objectForKey:@"Current Space"];
    if (currentSpace != nil && ![currentSpace isKindOfClass:[NSDictionary class]]) {
      return @[];
    }
    id selected = [currentSpace objectForKey:@"uuid"];
    if (selected != nil && ![selected isKindOfClass:[NSString class]]) {
      return @[];
    }

    id displayUUID = [monitorDictionary objectForKey:@"Display Identifier"];
    if (displayUUID != nil && ![displayUUID isKindOfClass:[NSString class]]) {
      return @[];
    }

    NSMutableArray<NSMutableDictionary *> *spaceNames = [NSMutableArray
      arrayWithCapacity:[spaces count]
    ];
    for (id spaceValue in spaces) {
      if (![spaceValue isKindOfClass:[NSDictionary class]]) {
        return @[];
      }
      id uuid = [spaceValue objectForKey:@"uuid"];
      if (![uuid isKindOfClass:[NSString class]]) {
        return @[];
      }

      id name = [names objectForKey:uuid];
      if (name != nil && ![name isKindOfClass:[NSString class]]) {
        return @[];
      }
      id type = [spaceValue objectForKey:@"type"];
      NSMutableDictionary *parsedSpace = [@{
        @"selected": @([uuid isEqualToString:selected]),
        @"name": name ?: @"",
        @"named": @(name != nil),
        @"type": [type isKindOfClass:[NSNumber class]] ? type : @0
      } mutableCopy];
      [spaceNames addObject:parsedSpace];
      [parsedSpace release];
    }

    Monitor *monitor = [[[Monitor alloc] init] autorelease];
    monitor.displayUUID = displayUUID;
    monitor.spaces = spaceNames;
    [parsedMonitors addObject:monitor];
  }
  return parsedMonitors;
}
