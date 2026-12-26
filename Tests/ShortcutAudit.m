#define main TabSwitch_original_main
#import "../Sources/main.m"
#undef main
typedef struct {BOOL passes;CGKeyCode key;CGEventFlags flags;} Result;
@interface ShortcutAudit:TabSwitch {
 @public BOOL filePane,selection,clipboardValid; NSUInteger finderOpens,cutStarts,desktopPosts,moveStarts;
}
-(void)resetFinder:(BOOL)finder;
-(Result)send:(CGEventType)type key:(CGKeyCode)key flags:(CGEventFlags)flags repeat:(BOOL)repeat;
@end
@implementation ShortcutAudit
-(void)resetFinder:(BOOL)finder {
 _enabled=YES;_disabledFeatures=0;_finder=finder;_chrome=!finder;_switchActive=NO;_switchCancelled=NO;_browserTabHeld=NO;
 _winEHeld=_winDHeld=_cutKeyHeld=_moveKeyHeld=_cutArmed=_cutPending=NO;finderOpens=cutStarts=desktopPosts=moveStarts=0;
 filePane=selection=clipboardValid=YES;
}
-(BOOL)finderFileContext:(BOOL)needSelection {return _finder&&filePane&&(!needSelection||selection);}
-(void)startFileCut {cutStarts++;_cutArmed=YES;}
-(void)moveFilesNative {moveStarts++;[self disarmCut];}
-(BOOL)canMoveFiles {return _cutArmed&&clipboardValid;}
-(void)openFinder {finderOpens++;}
-(void)showDesktopNative {desktopPosts++;}
-(Result)send:(CGEventType)type key:(CGKeyCode)key flags:(CGEventFlags)flags repeat:(BOOL)repeat {
 CGEventRef e=CGEventCreateKeyboardEvent(NULL,key,type!=kCGEventKeyUp);
 CGEventSetType(e,type);CGEventSetFlags(e,flags);CGEventSetIntegerValueField(e,kCGKeyboardEventAutorepeat,repeat);
 CGEventRef out=[self event:e type:type proxy:NULL];
 Result r={out!=NULL,out?(CGKeyCode)CGEventGetIntegerValueField(out,kCGKeyboardEventKeycode):0,out?CGEventGetFlags(out):0};
 CFRelease(e);return r;
}
@end
#define CHECK(x) do { if(!(x)){printf("FAIL line %d: %s\n",__LINE__,#x);errors++;} }while(0)
#define DOWN(k,f) [a send:kCGEventKeyDown key:(k) flags:(f) repeat:NO]
#define UP(k,f) [a send:kCGEventKeyUp key:(k) flags:(f) repeat:NO]
#define REPEAT(k,f) [a send:kCGEventKeyDown key:(k) flags:(f) repeat:YES]
int main(void){@autoreleasepool{
 ShortcutAudit *a=[ShortcutAudit new]; int errors=0;
 CGEventFlags opt=kCGEventFlagMaskAlternate|NX_DEVICELALTKEYMASK,cmd=kCGEventFlagMaskCommand|NX_DEVICELCMDKEYMASK,ctl=kCGEventFlagMaskControl|NX_DEVICELCTLKEYMASK,shift=kCGEventFlagMaskShift;
 Result r;
 for(int i=0;i<10000;i++){@autoreleasepool{
  [a resetFinder:NO];
  CHECK(!DOWN(kE,opt).passes);CHECK(!REPEAT(kE,opt).passes);CHECK(a->finderOpens==1);CHECK(!UP(kE,0).passes);
  CHECK(!DOWN(kD,opt).passes);CHECK(!REPEAT(kD,opt).passes);CHECK(a->desktopPosts==1);CHECK(!UP(kD,0).passes);
  r=DOWN(kE,opt|shift);CHECK(r.passes&&r.key==kE&&r.flags==(opt|shift));
  CHECK(DOWN(kE,cmd).passes);CHECK(DOWN(kD,ctl).key==kD);
  CHECK(DOWN(kX,cmd).key==kX);CHECK(DOWN(kV,cmd).flags==cmd);
  [a resetFinder:YES];
  r=DOWN(kX,cmd);CHECK(!r.passes&&a->cutStarts==1);CHECK(!REPEAT(kX,cmd).passes);CHECK(!UP(kX,cmd).passes);
  r=DOWN(kV,cmd);CHECK(!r.passes&&a->moveStarts==1);CHECK(!REPEAT(kV,cmd).passes);
  CHECK(!UP(kV,cmd).passes);CHECK(DOWN(kV,cmd).flags==cmd);
  [a resetFinder:YES];a->filePane=NO;CHECK(DOWN(kX,cmd).key==kX);CHECK(a->cutStarts==0);CHECK(DOWN(kV,cmd).flags==cmd);
  [a resetFinder:YES];a->selection=NO;CHECK(DOWN(kX,cmd).key==kX);CHECK(a->cutStarts==0);
  [a resetFinder:YES];CHECK(!DOWN(kX,cmd).passes);UP(kX,cmd);a->clipboardValid=NO;CHECK(DOWN(kV,cmd).flags==cmd);
  [a resetFinder:YES];CHECK(!DOWN(kX,cmd).passes);UP(kX,cmd);DOWN(kC,cmd);CHECK(DOWN(kV,cmd).flags==cmd);
  [a resetFinder:YES];CHECK(!DOWN(kX,cmd).passes);UP(kX,cmd);DOWN(kEsc,0);CHECK(DOWN(kV,cmd).flags==cmd);
  [a resetFinder:YES];CHECK(DOWN(kX,cmd|shift).key==kX);CHECK(DOWN(kV,cmd|shift).flags==(cmd|shift));
  [a resetFinder:YES]; [a setFeature:TSLOpenFinder enabled:NO persist:NO];
  CHECK(DOWN(kE,opt).passes);CHECK(UP(kE,0).passes);CHECK(a->finderOpens==0);
  CHECK(!DOWN(kD,opt).passes);CHECK(!UP(kD,0).passes);CHECK(a->desktopPosts==1);
  [a resetFinder:YES]; [a setFeature:TSLShowDesktop enabled:NO persist:NO];
  CHECK(DOWN(kD,opt).passes);CHECK(UP(kD,0).passes);CHECK(a->desktopPosts==0);
  CHECK(!DOWN(kE,opt).passes);[a setFeature:TSLOpenFinder enabled:NO persist:NO];
  CHECK(!REPEAT(kE,opt).passes);CHECK(!UP(kE,0).passes);CHECK(DOWN(kE,opt).passes);
  [a resetFinder:YES]; [a setFeature:TSLFileCut enabled:NO persist:NO];
  CHECK(DOWN(kX,cmd).passes);CHECK(UP(kX,cmd).passes);CHECK(DOWN(kV,cmd).passes);CHECK(a->cutStarts==0&&a->moveStarts==0);
  [a resetFinder:YES];CHECK(!DOWN(kX,cmd).passes);UP(kX,cmd);[a setFeature:TSLFileCut enabled:NO persist:NO];CHECK(DOWN(kV,cmd).passes);CHECK(a->moveStarts==0);
  [a setFeature:TSLFileCut enabled:YES persist:NO];CHECK(!DOWN(kX,cmd).passes);UP(kX,cmd);CHECK(!DOWN(kV,cmd).passes);UP(kV,cmd);
 }}
 printf("10000 Win+E/D and file-cut guarded move sequences: errors=%d\n",errors);
 return errors?1:0;
}}
