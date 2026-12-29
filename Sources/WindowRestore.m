#import "WindowRestore.h"
#ifdef TSL_TEST_DEBUG
#define TSLOG(...) fprintf(stderr,__VA_ARGS__)
#else
#define TSLOG(...) ((void)0)
#endif
NSUInteger TSLChooseWindow(const TSLWindowState *states, NSUInteger count, NSUInteger focused, NSUInteger main) {
    if(!states||!count||count>64) return NSNotFound;
    for(NSUInteger i=0;i<count;i++) if(states[i]!=TSLMinimized) return NSNotFound;
    if(focused<count)return focused;
    if(main<count)return main;
    return 0;
}
static CFTypeRef CopyAttribute(AXUIElementRef element, CFStringRef attribute) {
    CFTypeRef value=NULL;
    if(AXUIElementCopyAttributeValue(element,attribute,&value)!=kAXErrorSuccess) {
        if(value)CFRelease(value);return NULL;
    }
    return value;
}
static BOOL HasRole(AXUIElementRef e, CFStringRef attribute, CFStringRef expected) {
    CFTypeRef v=CopyAttribute(e,attribute);
    BOOL match=v&&CFGetTypeID(v)==CFStringGetTypeID()&&CFEqual(v,expected);
#ifdef TSL_TEST_DEBUG
    if (!match) fprintf(stderr,"role check %s found %s\n",[(__bridge NSString*)expected UTF8String],v&&CFGetTypeID(v)==CFStringGetTypeID()?[(__bridge NSString*)v UTF8String]:"null");
#endif
    if(v)CFRelease(v);
    return match;
}
// Finder always exposes its desktop as AXScrollArea/AXDesktop, even with all file windows closed.
// Filter only that exact non-window object, and only for Finder. Unknown objects otherwise remain conservative.
static CFTypeRef CopyUserWindows(AXUIElementRef app, BOOL isFinder) {
    CFTypeRef all=CopyAttribute(app,kAXWindowsAttribute);
    if(!isFinder || !all || CFGetTypeID(all)!=CFArrayGetTypeID())return all;
    CFArrayRef source=(CFArrayRef)all;
    CFMutableArrayRef filtered=CFArrayCreateMutable(kCFAllocatorDefault,CFArrayGetCount(source),&kCFTypeArrayCallBacks);
    if(!filtered){CFRelease(all);return NULL;}
    for(CFIndex i=0;i<CFArrayGetCount(source);i++){
        CFTypeRef w=CFArrayGetValueAtIndex(source,i);
        if(CFGetTypeID(w)==AXUIElementGetTypeID() &&
           HasRole((AXUIElementRef)w,kAXRoleAttribute,kAXScrollAreaRole) &&
           HasRole((AXUIElementRef)w,kAXSubroleAttribute,CFSTR("AXDesktop")))continue;
        CFArrayAppendValue(filtered,w);
    }
    CFRelease(all);return filtered;
}
static TSLWindowState WindowState(AXUIElementRef w) {
    if(!HasRole(w,kAXRoleAttribute,kAXWindowRole))return TSLUnknown;
    CFTypeRef v=CopyAttribute(w,kAXMinimizedAttribute);
    TSLWindowState state=TSLUnknown;
    if(v&&CFGetTypeID(v)==CFBooleanGetTypeID()){
        // A visible dialog or panel is still a reason not to change the user's layout.
        if(!CFBooleanGetValue((CFBooleanRef)v))state=TSLVisible;
        else if(HasRole(w,kAXSubroleAttribute,kAXStandardWindowSubrole))state=TSLMinimized;
    }
    if(v)CFRelease(v);
    return state;
}
static NSUInteger MatchIndex(CFArrayRef windows, CFTypeRef match) {
    if(!match||CFGetTypeID(match)!=AXUIElementGetTypeID())return NSNotFound;
    CFIndex count=CFArrayGetCount(windows);
    for(CFIndex i=0;i<count;i++)if(CFEqual(CFArrayGetValueAtIndex(windows,i),match))return (NSUInteger)i;
    return NSNotFound;
}
static TSLRestoreResult RestoreWindow(pid_t pid, BOOL closedOnly, BOOL (^stillSelected)(void)) {
    if(pid<=0 || !stillSelected || !stillSelected())return TSLRestoreSkipped;
    AXUIElementRef app=AXUIElementCreateApplication(pid);
    if(!app)return TSLRestoreFailed;
    AXUIElementSetMessagingTimeout(app,0.12f);
    BOOL isFinder=[[[NSRunningApplication runningApplicationWithProcessIdentifier:pid] bundleIdentifier] isEqualToString:@"com.apple.finder"];
    CFTypeRef all=CopyUserWindows(app,isFinder);
    TSLRestoreResult result=TSLRestoreSkipped;
    if(all&&CFGetTypeID(all)==CFArrayGetTypeID()) {
        CFArrayRef windows=(CFArrayRef)all;
        CFIndex count=CFArrayGetCount(windows);
        if(count==0 && stillSelected()){
            // Confirm zero actual AX windows twice, not a missing or inaccessible window array.
            [NSThread sleepForTimeInterval:closedOnly?0.08:0.15];
            CFTypeRef fresh=CopyUserWindows(app,isFinder);
            if(fresh && CFGetTypeID(fresh)==CFArrayGetTypeID() && CFArrayGetCount((CFArrayRef)fresh)==0 && stillSelected())
                result=TSLRestoreNeedsReopen;
            if(fresh)CFRelease(fresh);
        }
        if(!closedOnly&&count>0&&count<=64){
            TSLWindowState states[64]={0};
            BOOL eligible=YES;
            for(CFIndex i=0;i<count;i++){
                if(!stillSelected()){eligible=NO;break;}
                CFTypeRef item=CFArrayGetValueAtIndex(windows,i);
                if(CFGetTypeID(item)!=AXUIElementGetTypeID()){eligible=NO;break;}
                AXUIElementRef window=(AXUIElementRef)item;
                AXUIElementSetMessagingTimeout(window,0.12f);
                states[i]=WindowState(window); TSLOG("window %ld state=%ld\n", (long)i, (long)states[i]);
                if(states[i]!=TSLMinimized){eligible=NO;break;}
            }
            if(eligible && stillSelected()){
                CFTypeRef focused=CopyAttribute(app,kAXFocusedWindowAttribute);
                CFTypeRef main=CopyAttribute(app,kAXMainWindowAttribute);
                NSUInteger idx=TSLChooseWindow(states,(NSUInteger)count,MatchIndex(windows,focused),MatchIndex(windows,main));
                if(focused)CFRelease(focused);if(main)CFRelease(main);
                TSLOG("eligible chosen=%lu\n",(unsigned long)idx);
                if(idx!=NSNotFound){
                    // Revalidate all windows just before mutation; skip if another window appeared or was restored.
                    CFTypeRef fresh=CopyUserWindows(app,isFinder);
                    BOOL unchanged=fresh&&CFGetTypeID(fresh)==CFArrayGetTypeID()&&CFArrayGetCount((CFArrayRef)fresh)==count;
                    for(CFIndex i=0;unchanged&&i<count;i++){
                        CFTypeRef w=CFArrayGetValueAtIndex((CFArrayRef)fresh,i);
                        if(CFGetTypeID(w)!=AXUIElementGetTypeID()||MatchIndex(windows,w)==NSNotFound||WindowState((AXUIElementRef)w)!=TSLMinimized)unchanged=NO;
                    }
                    if(fresh)CFRelease(fresh);
                    AXUIElementRef chosen=(AXUIElementRef)CFArrayGetValueAtIndex(windows,(CFIndex)idx);
                    Boolean writable=0;
                    AXError settable=AXUIElementIsAttributeSettable(chosen,kAXMinimizedAttribute,&writable); TSLOG("unchanged=%d settableStatus=%d writable=%d\n",unchanged,settable,writable);
                    if(unchanged&&stillSelected()&&settable==kAXErrorSuccess&&writable){
                        if(stillSelected()&&AXUIElementSetAttributeValue(chosen,kAXMinimizedAttribute,kCFBooleanFalse)==kAXErrorSuccess){
                            // Raise only if it is still the selected app. Do not activate other apps.
                            if(stillSelected())AXUIElementPerformAction(chosen,kAXRaiseAction);
                            result=TSLRestoreSuccess;
                        }else result=TSLRestoreFailed;
                    }
                }
            }
        }
    }else result=TSLRestoreFailed;
    if(all)CFRelease(all);CFRelease(app);return result;
}
TSLRestoreResult TSLRestoreWindow(pid_t pid, BOOL (^stillSelected)(void)) {
    return RestoreWindow(pid, NO, stillSelected);
}
TSLRestoreResult TSLRestoreClosedWindow(pid_t pid, BOOL (^stillSelected)(void)) {
    return RestoreWindow(pid, YES, stillSelected);
}
// Must be called on the main queue immediately after the selected-app check.
BOOL TSLRequestReopen(pid_t pid, BOOL (^stillSelected)(void)) {
    if(pid<=0 || !stillSelected || !stillSelected())return NO;
    NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSURL *url=app.bundleURL;
    if(!app || app.terminated || app.activationPolicy!=NSApplicationActivationPolicyRegular || !url.isFileURL)return NO;
    NSWorkspaceOpenConfiguration *config=[NSWorkspaceOpenConfiguration configuration];
    config.createsNewApplicationInstance=NO;
    config.allowsRunningApplicationSubstitution=NO;
    config.addsToRecentItems=NO;
    // The selected app is already foreground. Do not steal focus if the user switches away.
    config.activates=NO;
    if(!stillSelected() || app.terminated)return NO;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:config completionHandler:nil];
    return YES;
}
int TSLWindowPolicySelfTest(void){
    TSLWindowState only[]={TSLMinimized}, two[]={TSLMinimized,TSLMinimized}, mixed[]={TSLMinimized,TSLVisible}, unknown[]={TSLMinimized,TSLUnknown};
    if(TSLChooseWindow(NULL,0,NSNotFound,NSNotFound)!=NSNotFound)return 10;
    if(TSLChooseWindow(only,1,NSNotFound,NSNotFound)!=0)return 11;
    if(TSLChooseWindow(two,2,1,0)!=1)return 12;
    if(TSLChooseWindow(two,2,NSNotFound,1)!=1)return 13;
    if(TSLChooseWindow(two,2,NSNotFound,NSNotFound)!=0)return 14;
    if(TSLChooseWindow(mixed,2,0,0)!=NSNotFound)return 15;
    if(TSLChooseWindow(unknown,2,0,0)!=NSNotFound)return 16;
    if(TSLChooseWindow(two,65,NSNotFound,NSNotFound)!=NSNotFound)return 17;
    return 0;
}
