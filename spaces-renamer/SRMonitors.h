#import <Foundation/Foundation.h>

// One display's Spaces, parsed from the CGSCopyManagedDisplaySpaces array. Each space
// dictionary carries:
//   selected  (uuid == the display's Current Space uuid)
//   name      (the custom name, empty when absent)
//   named     (a name entry exists, even when its string is empty)
//   type      (0 desktop, 4 full-screen; old plists may lack it, default 0)
@interface Monitor : NSObject
@property (nonatomic, strong) NSString *displayUUID;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *spaces;
@end

// Core parser for the preference-domain data. names is the raw { space-uuid : name }
// dictionary; monitors is the raw CGS monitor array. Returns an empty array on any shape it
// does not understand.
NSArray<Monitor *> *parseMonitorsFromRaw(NSDictionary *names, NSArray *monitors);
