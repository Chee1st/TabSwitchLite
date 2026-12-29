#define main TabSwitch_original_main
#import "../Sources/main.m"
#undef main
@interface GestureAudit:TabSwitch {
 @public NSUInteger posted,releases,restoreRequests,controlRestores; CGKeyCode lastKey; BOOL lastCancelled;
}
- (void)resetChrome:(BOOL)chrome;
- (CGEventFlags)sendType:(CGEventType)type key:(CGKeyCode)key flags:(CGEventFlags)flags;
- (BOOL)isSwitchActive;
@end
@implementation GestureAudit
- (void)resetChrome:(BOOL)chrome { _enabled=YES;_disabledFeatures=0;_chrome=chrome;_frontmostPID=123;_switchActive=NO;_browserTabHeld=NO;_switchCancelled=NO;posted=0;releases=0;restoreRequests=0;controlRestores=0;lastKey=0;lastCancelled=NO; }
// Intercept all synthetic posts: never post to the user's system event stream.
- (void)postFlags:(CGEventTapProxy)proxy key:(CGKeyCode)key flags:(CGEventFlags)flags { (void)proxy;posted++;if(!(flags&kCGEventFlagMaskCommand))releases++;if((key==59||key==62)&&(flags&kCGEventFlagMaskControl))controlRestores++; }
- (void)scheduleWindowRestore { lastCancelled=_switchCancelled; if([self featureEnabled:TSLWindowRestore]&&[self featureEnabled:TSLAppSwitch]&&!_switchCancelled&&_switchSourcePID>0)restoreRequests++; }
- (CGEventFlags)sendType:(CGEventType)type key:(CGKeyCode)key flags:(CGEventFlags)flags { CGEventRef e=CGEventCreateKeyboardEvent(NULL,key,type!=kCGEventKeyUp);CGEventSetType(e,type);CGEventSetFlags(e,flags); CGEventRef r=[self event:e type:type proxy:NULL]; CGEventFlags out=CGEventGetFlags(r); lastKey=(CGKeyCode)CGEventGetIntegerValueField(r,kCGKeyboardEventKeycode); CFRelease(e);return out; }
- (BOOL)isSwitchActive { return _switchActive; }
@end
int main(void){@autoreleasepool{
 const CGEventFlags ctrl=kCGEventFlagMaskControl|NX_DEVICELCTLKEYMASK, cmd=kCGEventFlagMaskCommand|NX_DEVICELCMDKEYMASK, shift=kCGEventFlagMaskShift|NX_DEVICELSHIFTKEYMASK;
 GestureAudit *a=[GestureAudit new];
 int errors=0;
 NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;
 for(int i=0;i<10000;i++){@autoreleasepool{
  [a resetChrome:YES];
  if([a sendType:kCGEventKeyDown key:48 flags:cmd]!=ctrl)errors++;
  if([a sendType:kCGEventKeyUp key:48 flags:cmd]!=ctrl)errors++;
  if([a sendType:kCGEventKeyDown key:48 flags:cmd|shift]!=(ctrl|shift))errors++;
  [a sendType:kCGEventKeyUp key:48 flags:cmd|shift];
  if([a sendType:kCGEventKeyDown key:8 flags:cmd]!=cmd)errors++;
  [a sendType:kCGEventKeyDown key:48 flags:ctrl];[a sendType:kCGEventKeyUp key:48 flags:ctrl];
  [a sendType:kCGEventKeyDown key:48 flags:ctrl|shift];[a sendType:kCGEventKeyUp key:48 flags:ctrl|shift];
  [a sendType:kCGEventFlagsChanged key:59 flags:0];
  if([a isSwitchActive]||a->restoreRequests!=1||a->lastCancelled)errors++;
 }}
 printf("normal 10000 browser/app-switch sequences: errors=%d; simulated runtime %.3fs\n",errors,NSProcessInfo.processInfo.systemUptime-start);
 [a resetChrome:YES];[a sendType:kCGEventKeyDown key:48 flags:ctrl];
 [a sendType:kCGEventKeyDown key:53 flags:ctrl];[a sendType:kCGEventKeyUp key:53 flags:ctrl];
 [a sendType:kCGEventKeyDown key:48 flags:ctrl];[a sendType:kCGEventKeyUp key:48 flags:ctrl];[a sendType:kCGEventFlagsChanged key:59 flags:0];
 if(a->restoreRequests!=1||a->lastCancelled||a->controlRestores!=1||[a isSwitchActive])errors++;
 printf("Escape then Tab again: restore requests=%lu, control restores=%lu, cancelled=%d\n",(unsigned long)a->restoreRequests,(unsigned long)a->controlRestores,a->lastCancelled);
 [a resetChrome:YES];[a sendType:kCGEventKeyDown key:48 flags:ctrl];
 [a sendType:kCGEventKeyDown key:53 flags:ctrl];[a sendType:kCGEventKeyUp key:53 flags:ctrl];
 CGEventFlags letter=[a sendType:kCGEventKeyDown key:12 flags:ctrl];
 if(letter!=ctrl||[a isSwitchActive]||a->restoreRequests||a->controlRestores!=1)errors++;
 printf("Escape then unrelated ALT+Q: output logical CMD=%d CTRL=%d\n",!!(letter&kCGEventFlagMaskCommand),!!(letter&kCGEventFlagMaskControl));
 [a sendType:kCGEventFlagsChanged key:59 flags:0];
 [a resetChrome:NO];[a sendType:kCGEventKeyDown key:48 flags:ctrl];[a sendType:kCGEventFlagsChanged key:55 flags:ctrl|cmd];
 CGEventFlags both=[a sendType:kCGEventFlagsChanged key:59 flags:cmd];
 if(both!=cmd||a->lastKey!=59||[a isSwitchActive]||a->restoreRequests)errors++;
 printf("Same-side physical CTRL still held: real logical CMD=%d, original release key=%u\n",!!(both&kCGEventFlagMaskCommand),a->lastKey);
 const CGEventFlags rightCmd=kCGEventFlagMaskCommand|NX_DEVICERCMDKEYMASK;
 [a resetChrome:NO];[a sendType:kCGEventKeyDown key:48 flags:ctrl];
 if([a sendType:kCGEventFlagsChanged key:54 flags:ctrl|rightCmd]!=(cmd|rightCmd))errors++;
 both=[a sendType:kCGEventFlagsChanged key:59 flags:rightCmd];
 if(both!=rightCmd||a->lastKey!=55||[a isSwitchActive]||a->restoreRequests)errors++;
 printf("Other-side physical CTRL still held: logical CMD=%d, synthetic release key=%u\n",!!(both&kCGEventFlagMaskCommand),a->lastKey);
 [a resetChrome:NO];[a sendType:kCGEventKeyDown key:48 flags:ctrl];[a sendType:kCGEventKeyDown key:53 flags:ctrl];
 [a sendType:kCGEventFlagsChanged key:59 flags:0];
 if(a->restoreRequests||[a isSwitchActive]||a->controlRestores)errors++;
 printf("Escape then immediate ALT release: no restore, switch inactive\n");
 [a resetChrome:NO];[a sendType:kCGEventKeyDown key:48 flags:ctrl];[a sendType:kCGEventKeyDown key:0 flags:0];
 printf("Missing flagsChanged release: active=%d restoreRequests=%lu (expected 0/1 only if genuine completed switch)\n",[a isSwitchActive],(unsigned long)a->restoreRequests);
 if([a isSwitchActive]||a->restoreRequests)errors++;
 [a resetChrome:YES];[a setFeature:TSLBrowserTabs enabled:NO persist:NO];
 if([a sendType:kCGEventKeyDown key:48 flags:cmd]!=cmd||[a sendType:kCGEventKeyUp key:48 flags:cmd]!=cmd)errors++;
 [a setFeature:TSLBrowserTabs enabled:YES persist:NO];if([a sendType:kCGEventKeyDown key:48 flags:cmd]!=ctrl)errors++;
 [a setFeature:TSLBrowserTabs enabled:NO persist:NO];if([a sendType:kCGEventKeyUp key:48 flags:cmd]!=ctrl)errors++;
 [a resetChrome:YES];[a setFeature:TSLAppSwitch enabled:NO persist:NO];
 if([a sendType:kCGEventKeyDown key:48 flags:ctrl]!=ctrl||a->posted||[a isSwitchActive])errors++;
 [a setFeature:TSLAppSwitch enabled:YES persist:NO];[a sendType:kCGEventKeyDown key:48 flags:ctrl];
 [a setFeature:TSLAppSwitch enabled:NO persist:NO];
 if([a isSwitchActive]||a->restoreRequests||a->controlRestores!=1)errors++;
 if(![a featureEnabled:TSLWindowRestore])errors++;
 [a setFeature:TSLAppSwitch enabled:YES persist:NO];if(![a featureEnabled:TSLWindowRestore])errors++;
 [a setFeature:TSLWindowRestore enabled:NO persist:NO];[a setFeature:TSLAppSwitch enabled:NO persist:NO];[a setFeature:TSLAppSwitch enabled:YES persist:NO];
 if([a featureEnabled:TSLWindowRestore])errors++;
 [a resetChrome:YES];[a setFeature:TSLWindowRestore enabled:NO persist:NO];
 if([a sendType:kCGEventKeyDown key:48 flags:ctrl]!=cmd)errors++;
 [a sendType:kCGEventFlagsChanged key:59 flags:0];if(a->restoreRequests||[a isSwitchActive])errors++;
 printf("Feature switches, held-key cleanup, restore gating verified\n");
 // First-icon reselection: probe once at the first post-release sample.
 if(!SameAppReopenCandidate(123,123,YES,7,7,0))errors++;
 for(NSUInteger a=1;a<=kLastRestoreAttempt;a++)if(SameAppReopenCandidate(123,123,YES,7,7,a))errors++;
 if(SameAppReopenCandidate(123,123,YES,8,7,0)||
    SameAppReopenCandidate(123,124,YES,7,7,0)||
    SameAppReopenCandidate(123,123,NO,7,7,0)||
    SameAppReopenCandidate(0,0,YES,7,7,0))errors++;
 printf("Same-app selection: first sample only, no intervening activation, regular app only\n");
 printf("Total gesture regression errors=%d\n",errors);
 return errors?1:0;
}}
