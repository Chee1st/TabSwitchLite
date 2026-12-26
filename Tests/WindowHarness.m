#import <Cocoa/Cocoa.h>
static NSString *gMode;
@interface FixtureDelegate:NSObject<NSApplicationDelegate>{NSMutableArray<NSWindow*> *_windows;}
@end
@implementation FixtureDelegate
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
 (void)sender;
 if(visible)return NO;
 if(![gMode isEqualToString:@"none"] && ![gMode isEqualToString:@"closed"])return NO;
 NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(80,120,200,100) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
 [w setAccessibilitySubrole:NSAccessibilityStandardWindowSubrole];w.title=@"Reopened test window";w.releasedWhenClosed=NO;
 if(!_windows)_windows=[NSMutableArray new];[_windows addObject:w];[w orderFront:nil];return NO;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
 (void)note;
 if([gMode isEqualToString:@"none"])return;
 _windows=[NSMutableArray new];
 for(int i=0;i<2;i++){
  NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(80+210*i,120,200,100) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
  [w setAccessibilitySubrole:NSAccessibilityStandardWindowSubrole];w.title=[NSString stringWithFormat:@"TabSwitch test %d",i+1];w.releasedWhenClosed=NO;
  [_windows addObject:w];[w orderFront:nil];
 }
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,200*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
   if([gMode isEqualToString:@"closed"]){for(NSWindow *w in self->_windows)[w close];return;}
   [self->_windows[0] miniaturize:nil];
   if([gMode isEqualToString:@"all"])[self->_windows[1] miniaturize:nil];
 });
}
@end
int main(int argc,const char *argv[]){@autoreleasepool{
 gMode=argc>1?[NSString stringWithUTF8String:argv[1]]:@"all";
 NSApplication *app=[NSApplication sharedApplication];[app setActivationPolicy:NSApplicationActivationPolicyRegular];
 __attribute__((objc_precise_lifetime)) FixtureDelegate *delegate=[FixtureDelegate new];app.delegate=delegate;[app run];
}return 0;}
