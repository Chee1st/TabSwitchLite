#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>

typedef NS_ENUM(NSInteger, TSLWindowState) { TSLUnknown=0, TSLVisible=1, TSLMinimized=2 };
// Return exactly one minimized window index, or NSNotFound. Conservatively leave unknown/visible windows alone.
NSUInteger TSLChooseWindow(const TSLWindowState *states, NSUInteger count, NSUInteger focused, NSUInteger main);
typedef NS_ENUM(NSInteger, TSLRestoreResult) { TSLRestoreSkipped, TSLRestoreSuccess, TSLRestoreFailed, TSLRestoreNeedsReopen };
TSLRestoreResult TSLRestoreWindow(pid_t pid, BOOL (^stillSelected)(void));
// Same-app reselection may reopen a closed last window, but never unminimizes.
TSLRestoreResult TSLRestoreClosedWindow(pid_t pid, BOOL (^stillSelected)(void));
BOOL TSLRequestReopen(pid_t pid, BOOL (^stillSelected)(void));
int TSLWindowPolicySelfTest(void);
