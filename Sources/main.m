#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/hidsystem/IOLLEvent.h>
#include <stdio.h>
#import "WindowRestore.h"

static BOOL gAutoEnable=NO,gPreviewOnly=NO,gPreviewLight=NO;
typedef NS_OPTIONS(NSUInteger, TSLFeature) {
    TSLAppSwitch=1u<<0, TSLBrowserTabs=1u<<1, TSLWindowRestore=1u<<2,
    TSLOpenFinder=1u<<3, TSLShowDesktop=1u<<4, TSLFileCut=1u<<5,
    TSLAllFeatures=(1u<<6)-1
};
static NSString *const kDisabledFeaturesPreference=@"DisabledFeaturesV1";
static NSTextField *TSLLabel(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color, NSRect frame) {
    NSTextField *label=[NSTextField labelWithString:text];
    label.font=[NSFont systemFontOfSize:size weight:weight];label.textColor=color;label.frame=frame;
    label.lineBreakMode=NSLineBreakByTruncatingTail;return label;
}
// Match the chosen stacked-window glyph while replacing its title-bar dots
// with a small scissors mark. A 19x16 point template stays crisp on Retina.
static NSImage *TSLCutStatusImage(void) {
    NSImage *scissors=[[NSImage imageWithSystemSymbolName:@"scissors" accessibilityDescription:nil]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:6.8 weight:NSFontWeightSemibold]];
    NSImage *image=[NSImage imageWithSize:NSMakeSize(19,16) flipped:NO drawingHandler:^BOOL(NSRect rect){
        (void)rect;
        NSBezierPath *back=[NSBezierPath bezierPath];
        [back moveToPoint:NSMakePoint(4.6,5)];
        [back lineToPoint:NSMakePoint(3.4,5)];
        [back curveToPoint:NSMakePoint(1.2,7.2) controlPoint1:NSMakePoint(2,5) controlPoint2:NSMakePoint(1.2,6)];
        [back lineToPoint:NSMakePoint(1.2,12)];
        [back curveToPoint:NSMakePoint(3.4,14.2) controlPoint1:NSMakePoint(1.2,13.2) controlPoint2:NSMakePoint(2.2,14.2)];
        [back lineToPoint:NSMakePoint(11.9,14.2)];
        [back curveToPoint:NSMakePoint(14.1,12) controlPoint1:NSMakePoint(13.2,14.2) controlPoint2:NSMakePoint(14.1,13.3)];
        [back lineToPoint:NSMakePoint(14.1,11.4)];
        back.lineWidth=1.45;back.lineCapStyle=NSLineCapStyleRound;back.lineJoinStyle=NSLineJoinStyleRound;
        [NSColor.blackColor setStroke];[back stroke];
        NSBezierPath *front=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(5.1,1.4,12.6,10.3) xRadius:2.4 yRadius:2.4];
        front.lineWidth=1.45;[front stroke];
        if(scissors)[scissors drawAtPoint:NSMakePoint(11.4-scissors.size.width/2,6.55-scissors.size.height/2)
            fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
        return YES;
    }];
    image.template=YES;return image;
}
static const NSUInteger kLastRestoreAttempt=4;
// Selecting the first icon may leave the same app foreground with no activation
// notification. Start a separate zero-window probe 60 ms after release;
// the second AX check 80 ms later and the activation/generation guards make
// this a ~140 ms request path. Keep the original 120–600 ms changed-app polling.
static BOOL SameAppReopenCandidate(pid_t pid, pid_t source, BOOL regular, uint64_t activation, uint64_t startActivation, NSUInteger attempt) {
    return pid>0 && pid==source && regular && activation==startActivation && attempt==0;
}
static const CGKeyCode kTab=48, kLeftCommand=55, kRightCommand=54;
static const CGKeyCode kD=2,kE=14,kX=7,kC=8,kV=9,kEsc=53;
static const int64_t kSyntheticMarker=0x5441424c495445LL;
static const CGEventFlags kMajorMask=kCGEventFlagMaskCommand|kCGEventFlagMaskControl|kCGEventFlagMaskAlternate|kCGEventFlagMaskShift|kCGEventFlagMaskSecondaryFn;
static const CGEventFlags kControlBits=kCGEventFlagMaskControl|NX_DEVICELCTLKEYMASK|NX_DEVICERCTLKEYMASK;
static const CGEventFlags kCommandBits=kCGEventFlagMaskCommand|NX_DEVICELCMDKEYMASK|NX_DEVICERCMDKEYMASK;

static BOOL ExactGesture(CGEventFlags flags, CGEventFlags modifier) {
    CGEventFlags retained=flags & (kMajorMask & ~kCGEventFlagMaskShift);
    return retained == modifier;
}
static CGEventFlags AsControl(CGEventFlags flags) {
    return (flags & ~(kCommandBits|kControlBits)) | kCGEventFlagMaskControl | NX_DEVICELCTLKEYMASK;
}
static CGEventFlags AsCommand(CGEventFlags flags, BOOL right) {
    return (flags & ~kControlBits) | kCGEventFlagMaskCommand | (right ? NX_DEVICERCMDKEYMASK : NX_DEVICELCMDKEYMASK);
}
static BOOL PhysicalCommandOwnsSyntheticSide(CGEventFlags flags, BOOL right) {
    if(!(flags&kCGEventFlagMaskCommand))return NO;
    CGEventFlags sides=flags&(NX_DEVICELCMDKEYMASK|NX_DEVICERCMDKEYMASK);
    // Absent device-side information, conservatively keep the physically held Command.
    return !sides || (sides&(right?NX_DEVICERCMDKEYMASK:NX_DEVICELCMDKEYMASK));
}
static CGEventFlags WithoutControlCommand(CGEventFlags flags) { return flags & ~(kCommandBits | kControlBits); }
static BOOL IsChrome(NSString *identifier) { return [identifier isEqualToString:@"com.google.Chrome"]; }
static BOOL IsFinder(NSString *identifier) { return [identifier isEqualToString:@"com.apple.finder"]; }
static BOOL ExactNoShift(CGEventFlags flags,CGEventFlags modifier) { return (flags&kMajorMask)==modifier; }
static BOOL HasFilePasteboard(NSPasteboard *pb) {
    // Metadata only: never read file names, file URLs, or clipboard text.
    return [pb availableTypeFromArray:@[NSPasteboardTypeFileURL,@"NSFilenamesPboardType"]]!=nil;
}
static CFTypeRef CopyFinderAttribute(AXUIElementRef e,CFStringRef key,NSTimeInterval deadline) {
    NSTimeInterval remaining=deadline-NSProcessInfo.processInfo.systemUptime;
    if(remaining<=0)return NULL;
    AXUIElementSetMessagingTimeout(e,(float)MIN(0.015,remaining));
    CFTypeRef v=NULL;
    if(AXUIElementCopyAttributeValue(e,key,&v)!=kAXErrorSuccess){if(v)CFRelease(v);return NULL;}
    return v;
}
static BOOL FinderAttributeIs(AXUIElementRef e, CFStringRef key, CFStringRef expected,NSTimeInterval deadline) {
    CFTypeRef v=CopyFinderAttribute(e,key,deadline); BOOL ok=v&&CFEqual(v,expected); if(v)CFRelease(v);return ok;
}
static BOOL FinderSelectionIn(AXUIElementRef e,CFStringRef key,NSTimeInterval deadline) {
    CFTypeRef v=CopyFinderAttribute(e,key,deadline);
    BOOL ok=v&&CFGetTypeID(v)==CFArrayGetTypeID()&&CFArrayGetCount(v)>0;
    if(v)CFRelease(v);
    return ok;
}
// No window-content/title access; fail open when focused UI isn't a known file pane.
// Finder's sidebar, dialogs and editable text are excluded. Each AX request has a short timeout.
static BOOL FinderFileContext(pid_t pid, BOOL needSelection) {
    if(pid<=0)return NO;
    AXUIElementRef application=AXUIElementCreateApplication(pid); if(!application)return NO;
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+0.055;
    CFTypeRef node=CopyFinderAttribute(application,kAXFocusedUIElementAttribute,deadline);
    CFRelease(application);
    BOOL filePane=NO,selected=NO,blocked=NO;
    for(int depth=0;node&&CFGetTypeID(node)==AXUIElementGetTypeID()&&depth<5;depth++){
        AXUIElementRef e=(AXUIElementRef)node;
        CFTypeRef rawRole=CopyFinderAttribute(e,kAXRoleAttribute,deadline);
        if(!rawRole||CFGetTypeID(rawRole)!=CFStringGetTypeID()){if(rawRole)CFRelease(rawRole);blocked=YES;break;}
        NSString *role=(__bridge NSString*)rawRole;
        if([@[@"AXTextField",@"AXTextArea",@"AXComboBox",@"AXSearchField",@"AXToolbar",@"AXSheet",@"AXDialog",@"AXMenu",@"AXMenuItem",@"AXPopUpButton",@"AXButton"] containsObject:role]||
           FinderAttributeIs(e,kAXSubroleAttribute,CFSTR("AXSourceList"),deadline)){blocked=YES;CFRelease(rawRole);break;}
        if([@[@"AXOutline",@"AXTable",@"AXList",@"AXScrollArea",@"AXGroup"] containsObject:role]){
            CFTypeRef idRef=CopyFinderAttribute(e,CFSTR("AXIdentifier"),deadline);
            if(idRef&&CFGetTypeID(idRef)==CFStringGetTypeID()&&[(__bridge NSString*)idRef localizedCaseInsensitiveContainsString:@"sidebar"])blocked=YES;
            if(idRef)CFRelease(idRef);
            if([@[@"AXOutline",@"AXTable",@"AXList",@"AXScrollArea"] containsObject:role] ||
               FinderAttributeIs(e,kAXSubroleAttribute,CFSTR("AXDesktop"),deadline))filePane=YES;
            if(needSelection && !selected)selected=FinderSelectionIn(e,kAXSelectedChildrenAttribute,deadline)||FinderSelectionIn(e,kAXSelectedRowsAttribute,deadline);
        }
        BOOL stop=[role isEqualToString:@"AXWindow"]||[role isEqualToString:@"AXApplication"];
        CFRelease(rawRole);
        if(stop||blocked)break;
        CFTypeRef parent=CopyFinderAttribute(e,kAXParentAttribute,deadline);
        CFRelease(node);node=parent;
    }
    if(node)CFRelease(node);
    return NSProcessInfo.processInfo.systemUptime<deadline&&!blocked&&filePane&&(!needSelection||selected);
}


// Finder's own Edit commands, identified by key equivalent and modifier mask.
// Never read item titles (they can contain private filenames).
static BOOL FinderPressEdit(pid_t pid, NSString *key, int modifiers) {
    if(pid<=0||NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=pid)return NO;
    AXUIElementRef app=AXUIElementCreateApplication(pid);
    if(!app)return NO;
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+.18;
    CFTypeRef bar=CopyFinderAttribute(app,kAXMenuBarAttribute,deadline);
    CFRelease(app);
    if(!bar)return NO;
    CFTypeRef top=CopyFinderAttribute((AXUIElementRef)bar,kAXChildrenAttribute,deadline);
    CFRelease(bar);
    BOOL success=NO;
    if(top&&CFGetTypeID(top)==CFArrayGetTypeID()){
        for(id item in (__bridge NSArray*)top){
            AXUIElementRef menuItem=(__bridge AXUIElementRef)item;
            CFTypeRef title=CopyFinderAttribute(menuItem,kAXTitleAttribute,deadline);
            BOOL edit=title&&(CFEqual(title,CFSTR("编辑"))||CFEqual(title,CFSTR("Edit")));
            if(title)CFRelease(title);
            if(!edit)continue;
            CFTypeRef menus=CopyFinderAttribute(menuItem,kAXChildrenAttribute,deadline);
            if(menus&&CFGetTypeID(menus)==CFArrayGetTypeID()){
                for(id menu in (__bridge NSArray*)menus){
                    CFTypeRef children=CopyFinderAttribute((__bridge AXUIElementRef)menu,kAXChildrenAttribute,deadline);
                    if(children&&CFGetTypeID(children)==CFArrayGetTypeID()){
                        for(id child in (__bridge NSArray*)children){
                            AXUIElementRef c=(__bridge AXUIElementRef)child;
                            CFTypeRef ch=CopyFinderAttribute(c,kAXMenuItemCmdCharAttribute,deadline);
                            BOOL matches=ch&&CFGetTypeID(ch)==CFStringGetTypeID()&&[(__bridge NSString*)ch caseInsensitiveCompare:key]==NSOrderedSame;
                            if(ch)CFRelease(ch);
                            if(!matches)continue;
                            CFTypeRef mod=CopyFinderAttribute(c,kAXMenuItemCmdModifiersAttribute,deadline);
                            int value=-1;
                            if(mod&&CFGetTypeID(mod)==CFNumberGetTypeID())CFNumberGetValue((CFNumberRef)mod,kCFNumberIntType,&value);
                            if(mod)CFRelease(mod);
                            if(value!=modifiers)continue;
                            CFTypeRef enabled=CopyFinderAttribute(c,kAXEnabledAttribute,deadline);
                            BOOL available=enabled&&CFEqual(enabled,kCFBooleanTrue);
                            if(enabled)CFRelease(enabled);
                            if(available&&NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==pid&&NSProcessInfo.processInfo.systemUptime<deadline){
                                AXUIElementSetMessagingTimeout(c,.10);
                                success=AXUIElementPerformAction(c,kAXPressAction)==kAXErrorSuccess;
                            }
                            break;
                        }
                    }
                    if(children)CFRelease(children);
                    if(success)break;
                }
            }
            if(menus)CFRelease(menus);
            break;
        }
    }
    if(top)CFRelease(top);
    return success;
}

@interface TabSwitch : NSObject <NSApplicationDelegate,NSMenuDelegate> {
    CFMachPortRef _tap;
    CFRunLoopSourceRef _source;
    NSStatusItem *_status;
    NSImage *_statusNormalImage,*_statusCutImage;
    NSMenuItem *_state, *_enable;
    NSWindow *_settingsWindow;
    NSTextField *_panelState,*_permissionState,*_restoreHint;
    NSButton *_permissionButton;
    NSSwitch *_masterSwitch;
    NSMutableArray<NSSwitch*> *_featureSwitches;
    NSUInteger _disabledFeatures;
    BOOL _enabled, _chrome, _browserTabHeld, _switchActive, _rightModifier, _switchCancelled;
    BOOL _finder, _winEHeld, _winDHeld, _cutKeyHeld, _moveKeyHeld, _cutArmed, _cutPending;
    NSInteger _cutChangeCount;
    uint64_t _cutGeneration;
    pid_t _frontmostPID, _lastActivationPID, _switchSourcePID;
    NSTimeInterval _switchStart, _lastActivationTime;
    uint64_t _restoreGeneration, _activationGeneration, _switchStartActivation;
    dispatch_queue_t _restoreQueue;
    CGEventFlags _lastFlags;
    id _activationObserver;
}
- (CGEventRef)event:(CGEventRef)event type:(CGEventType)type proxy:(CGEventTapProxy)proxy;
- (void)showControl;
- (void)requestPermission:(id)sender;
- (void)toggle:(id)sender;
- (void)quit:(id)sender;
- (void)refreshSettingsPanel;
- (void)refreshCutIndicator;
- (void)disarmCut;
- (BOOL)featureEnabled:(TSLFeature)feature;
- (void)setFeature:(TSLFeature)feature enabled:(BOOL)enabled persist:(BOOL)persist;
@end

static CGEventRef HandleEvent(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *userInfo) {
    return [(__bridge TabSwitch *)userInfo event:event type:type proxy:proxy];
}

@implementation TabSwitch
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [NSApp setActivationPolicy:gPreviewOnly?NSApplicationActivationPolicyRegular:NSApplicationActivationPolicyAccessory];
    _disabledFeatures=(NSUInteger)[NSUserDefaults.standardUserDefaults integerForKey:kDisabledFeaturesPreference]&TSLAllFeatures;
    if(gPreviewOnly){if(gPreviewLight)NSApp.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];[self showControl];return;}
    NSRunningApplication *front=NSWorkspace.sharedWorkspace.frontmostApplication;
    _chrome=IsChrome(front.bundleIdentifier);_finder=IsFinder(front.bundleIdentifier);_frontmostPID=front.processIdentifier;
    _restoreQueue=dispatch_queue_create("org.tabswitchlite.TabSwitchLite.window-restoration",DISPATCH_QUEUE_SERIAL);
    __weak TabSwitch *weakSelf=self;
    _activationObserver=[NSWorkspace.sharedWorkspace.notificationCenter
      addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:NSOperationQueue.mainQueue
      usingBlock:^(NSNotification *note){
        TabSwitch *strongSelf=weakSelf;
        if (strongSelf){
            NSRunningApplication *app=note.userInfo[NSWorkspaceApplicationKey];
            strongSelf->_chrome=IsChrome(app.bundleIdentifier);strongSelf->_finder=IsFinder(app.bundleIdentifier);
            strongSelf->_frontmostPID=app.processIdentifier;
            strongSelf->_lastActivationPID=app.processIdentifier;
            strongSelf->_lastActivationTime=NSProcessInfo.processInfo.systemUptime;
            strongSelf->_activationGeneration++;
            if(strongSelf->_cutArmed && NSPasteboard.generalPasteboard.changeCount!=strongSelf->_cutChangeCount)[strongSelf disarmCut];
        }
      }];
    _status=[[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    NSImageSymbolConfiguration *statusConfig=[NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightMedium];
    _statusNormalImage=[[NSImage imageWithSystemSymbolName:@"macwindow.on.rectangle" accessibilityDescription:@"应用切换"] imageWithSymbolConfiguration:statusConfig];
    _statusCutImage=TSLCutStatusImage();
    _statusNormalImage.template=YES;_statusCutImage.template=YES;
    _status.button.imagePosition=NSImageOnly;
    [self refreshCutIndicator];
    NSMenu *menu=[NSMenu new];menu.delegate=self;
    _state=[[NSMenuItem alloc] initWithTitle:@"当前：暂停" action:nil keyEquivalent:@""];
    _state.enabled=NO; [menu addItem:_state];
    _enable=[[NSMenuItem alloc] initWithTitle:@"启用" action:@selector(toggle:) keyEquivalent:@""];
    _enable.target=self; [menu addItem:_enable];
    NSMenuItem *settings=[[NSMenuItem alloc] initWithTitle:@"功能设置…" action:@selector(showSettings:) keyEquivalent:@","];
    settings.target=self;[menu addItem:settings];[menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *permission=[[NSMenuItem alloc] initWithTitle:@"请求辅助功能权限（不启动）" action:@selector(requestPermission:) keyEquivalent:@""];
    permission.target=self;[menu addItem:permission];
    NSMenuItem *detect=[[NSMenuItem alloc] initWithTitle:@"检测键盘…" action:@selector(detectKeyboard:) keyEquivalent:@""];
    detect.target=self;[menu addItem:detect];
    NSMenuItem *login=[[NSMenuItem alloc] initWithTitle:@"登录项设置…" action:@selector(openLoginSettings:) keyEquivalent:@""];
    login.target=self;[menu addItem:login];
    NSMenuItem *reset=[[NSMenuItem alloc] initWithTitle:@"恢复功能默认设置…" action:@selector(resetFeatures:) keyEquivalent:@""];
    reset.target=self;[menu addItem:reset];
    NSMenuItem *about=[[NSMenuItem alloc] initWithTitle:@"关于 TabSwitch Lite" action:@selector(showAbout:) keyEquivalent:@""];
    about.target=self;[menu addItem:about];[menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *quit=[[NSMenuItem alloc] initWithTitle:@"退出 TabSwitch Lite" action:@selector(quit:) keyEquivalent:@""];
    quit.target=self; [menu addItem:quit]; _status.menu=menu;
    // Deliberately start paused. Never overlap the existing Karabiner rules.
    dispatch_async(dispatch_get_main_queue(), ^{if(gAutoEnable){[self toggle:nil];if(!self->_enabled)[self showControl];}else [self showControl];});
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender;(void)flag;[self showControl];return NO;
}
- (BOOL)featureEnabled:(TSLFeature)feature {return (_disabledFeatures&feature)==0;}
- (void)setFeature:(TSLFeature)feature enabled:(BOOL)enabled persist:(BOOL)persist {
    if(!(feature&TSLAllFeatures)||(feature&(feature-1)))return;
    BOOL was=[self featureEnabled:feature];if(was==enabled)return;
    if(enabled)_disabledFeatures&=~feature;else _disabledFeatures|=feature;
    if(!enabled){
        if(feature==TSLWindowRestore||feature==TSLAppSwitch)_restoreGeneration++;
        if(feature==TSLAppSwitch&&_switchActive){_switchCancelled=YES;[self releaseSwitch:NULL restoringControl:YES];}
        if(feature==TSLFileCut)[self disarmCut];
        // Held key-up still completes its original gesture; disabling blocks only new gestures.
    }
    if(persist&&!gPreviewOnly)[NSUserDefaults.standardUserDefaults setInteger:(NSInteger)_disabledFeatures forKey:kDisabledFeaturesPreference];
    [self refreshSettingsPanel];
}
- (void)changeFeature:(NSSwitch *)sender {
    [self setFeature:(TSLFeature)sender.tag enabled:sender.state==NSControlStateValueOn persist:YES];
}
- (void)showSettings:(id)sender {(void)sender;[self showControl];}
- (void)refreshSettingsPanel {
    if(!_settingsWindow)return;
    _masterSwitch.state=_enabled?NSControlStateValueOn:NSControlStateValueOff;
    _masterSwitch.enabled=!gPreviewOnly;
    _panelState.stringValue=gPreviewOnly?@"预览模式 · 所有功能未生效":(_enabled?@"总开关：已启用":@"总开关：暂停（下方仅配置）");
    _panelState.textColor=_enabled?NSColor.systemGreenColor:NSColor.secondaryLabelColor;
    BOOL trusted=!gPreviewOnly&&AXIsProcessTrusted();
    _permissionState.stringValue=gPreviewOnly?@"预览模式 · 不申请权限":(trusted?@"辅助功能：已授权":@"辅助功能：未授权");
    _permissionState.textColor=gPreviewOnly?NSColor.secondaryLabelColor:(trusted?NSColor.systemGreenColor:NSColor.systemOrangeColor);
    _permissionButton.enabled=!gPreviewOnly;_permissionButton.title=trusted?@"权限设置":@"去设置";
    _restoreHint.stringValue=[self featureEnabled:TSLAppSwitch]?@"恢复最小化窗口，必要时重新打开界面":@"依赖应用切换；开启上一项后可用";
    for(NSSwitch *sw in _featureSwitches){
        TSLFeature f=(TSLFeature)sw.tag;
        BOOL available=!gPreviewOnly&&(f!=TSLWindowRestore||[self featureEnabled:TSLAppSwitch]);
        sw.state=available&&[self featureEnabled:f]?NSControlStateValueOn:NSControlStateValueOff;
        sw.enabled=available;
    }
}
- (void)showControl {
    if(!_settingsWindow){
        const CGFloat W=620,H=500;
        _settingsWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,W,H)
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        _settingsWindow.title=@"TabSwitch Lite";_settingsWindow.releasedWhenClosed=NO;
        NSView *content=_settingsWindow.contentView;
        NSImageView *logo=[[NSImageView alloc] initWithFrame:NSMakeRect(22,H-70,48,48)];
        logo.image=NSApp.applicationIconImage;logo.imageScaling=NSImageScaleProportionallyUpOrDown;[content addSubview:logo];
        [content addSubview:TSLLabel(@"TabSwitch Lite",24,NSFontWeightSemibold,NSColor.labelColor,NSMakeRect(82,H-47,355,30))];
        [content addSubview:TSLLabel(@"熟悉的 Windows 快捷键，原生 Mac 体验",12,NSFontWeightRegular,NSColor.secondaryLabelColor,NSMakeRect(83,H-67,390,18))];
        _masterSwitch=[[NSSwitch alloc] initWithFrame:NSMakeRect(W-67,H-53,44,26)];
        _masterSwitch.controlSize=NSControlSizeLarge;[_masterSwitch sizeToFit];
        NSRect masterFrame=_masterSwitch.frame;masterFrame.origin=NSMakePoint(W-24-masterFrame.size.width,H-40-masterFrame.size.height/2);_masterSwitch.frame=masterFrame;
        _masterSwitch.target=self;_masterSwitch.action=@selector(toggle:);_masterSwitch.accessibilityLabel=@"总开关";[content addSubview:_masterSwitch];
        _panelState=TSLLabel(@"",11,NSFontWeightMedium,NSColor.secondaryLabelColor,NSMakeRect(W-236,H-78,213,18));
        _panelState.alignment=NSTextAlignmentRight;[content addSubview:_panelState];
        _permissionState=TSLLabel(@"",12,NSFontWeightMedium,NSColor.secondaryLabelColor,NSMakeRect(83,H-90,170,18));[content addSubview:_permissionState];
        _permissionButton=[NSButton buttonWithTitle:@"去设置" target:self action:@selector(openPermissionSettings:)];
        _permissionButton.controlSize=NSControlSizeSmall;_permissionButton.frame=NSMakeRect(252,H-94,78,25);[content addSubview:_permissionButton];
        NSBox *card=[[NSBox alloc] initWithFrame:NSMakeRect(20,72,W-40,324)];
        card.boxType=NSBoxCustom;card.borderWidth=1;card.borderColor=NSColor.separatorColor;
        card.fillColor=NSColor.controlBackgroundColor;card.cornerRadius=12;card.contentViewMargins=NSZeroSize;[content addSubview:card];
        NSView *rows=card.contentView;
        NSArray *features=@[
          @[@(TSLAppSwitch),@"应用切换",@"Alt + Tab",@"像 Windows 一样在应用间切换",@"square.on.square"],
          @[@(TSLBrowserTabs),@"Chrome 标签切换",@"Ctrl + Tab",@"在 Chrome 的标签页间切换",@"rectangle.split.3x1"],
          @[@(TSLWindowRestore),@"窗口自动恢复",@"随应用切换",@"恢复最小化窗口，必要时重新打开界面",@"macwindow"],
          @[@(TSLOpenFinder),@"打开个人文件夹",@"Win + E",@"在访达中打开主目录",@"folder"],
          @[@(TSLShowDesktop),@"显示桌面",@"Win + D",@"切换 macOS 显示桌面的状态",@"desktopcomputer"],
          @[@(TSLFileCut),@"访达文件剪切",@"Ctrl + X / V",@"剪切后粘贴即移动文件，普通复制不变",@"scissors"]
        ];
        _featureSwitches=[NSMutableArray new];
        for(NSUInteger i=0;i<features.count;i++){
            NSArray *f=features[i];CGFloat y=324-(i+1)*54;
            NSImageView *icon=[[NSImageView alloc] initWithFrame:NSMakeRect(16,y+14.5,25,25)];
            icon.image=[NSImage imageWithSystemSymbolName:f[4] accessibilityDescription:nil];
            icon.symbolConfiguration=[NSImageSymbolConfiguration configurationWithPointSize:19 weight:NSFontWeightMedium];
            icon.contentTintColor=NSColor.controlAccentColor;[rows addSubview:icon];
            [rows addSubview:TSLLabel(f[1],14,NSFontWeightSemibold,NSColor.labelColor,NSMakeRect(54,y+27,320,20))];
            NSTextField *hint=TSLLabel(f[3],11,NSFontWeightRegular,[NSColor.labelColor colorWithAlphaComponent:.78],NSMakeRect(54,y+9,329,17));
            [rows addSubview:hint];if([f[0] unsignedIntegerValue]==TSLWindowRestore)_restoreHint=hint;
            NSTextField *key=TSLLabel(f[2],12,NSFontWeightMedium,NSColor.secondaryLabelColor,NSMakeRect(366,y+17,132,20));
            key.alignment=NSTextAlignmentRight;[rows addSubview:key];
            NSSwitch *sw=[[NSSwitch alloc] initWithFrame:NSMakeRect(527,y+18,44,26)];
            sw.controlSize=NSControlSizeSmall;[sw sizeToFit];
            NSRect swFrame=sw.frame;swFrame.origin=NSMakePoint(578-24-swFrame.size.width,y+(54-swFrame.size.height)/2);sw.frame=swFrame;
            sw.tag=[f[0] integerValue];sw.target=self;sw.action=@selector(changeFeature:);sw.accessibilityLabel=f[1];
            [_featureSwitches addObject:sw];[rows addSubview:sw];
            if(i<features.count-1){NSBox *line=[[NSBox alloc] initWithFrame:NSMakeRect(54,y,500,1)];line.boxType=NSBoxSeparator;[rows addSubview:line];}
        }
        [content addSubview:TSLLabel(@"键盘映射前提",12,NSFontWeightSemibold,NSColor.labelColor,NSMakeRect(23,42,170,18))];
        [content addSubview:TSLLabel(@"实体 Ctrl → ⌘    Win → ⌥    Alt → ⌃",12,NSFontWeightRegular,NSColor.labelColor,NSMakeRect(23,21,420,18))];
        NSButton *detect=[NSButton buttonWithTitle:@"检测键盘…" target:self action:@selector(detectKeyboard:)];
        detect.controlSize=NSControlSizeSmall;detect.frame=NSMakeRect(W-145,40,122,25);[content addSubview:detect];
        NSString *ver=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]?:@"0.4.1";
        NSTextField *version=TSLLabel([@"v" stringByAppendingString:ver],11,NSFontWeightRegular,NSColor.tertiaryLabelColor,NSMakeRect(W-100,19,77,18));version.alignment=NSTextAlignmentRight;[content addSubview:version];
        [_settingsWindow center];
    }
    [self refreshSettingsPanel];[NSApp activateIgnoringOtherApps:YES];[_settingsWindow makeKeyAndOrderFront:nil];
}
- (void)openPermissionSettings:(id)sender {
    (void)sender;if(gPreviewOnly)return;
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}
- (void)openLoginSettings:(id)sender {
    (void)sender;if(gPreviewOnly)return;
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.LoginItems-Settings.extension"]];
}
- (void)resetFeatures:(id)sender {
    (void)sender;NSAlert *a=[NSAlert new];a.messageText=@"恢复默认功能开关？";
    a.informativeText=@"六项功能恢复为已选，不会改动系统键位、辅助功能权限或开机启动设置。";
    [a addButtonWithTitle:@"恢复"];[a addButtonWithTitle:@"取消"];
    if([a runModal]!=NSAlertFirstButtonReturn)return;
    for(NSUInteger bit=1;bit<=TSLFileCut;bit<<=1)[self setFeature:(TSLFeature)bit enabled:YES persist:NO];
    if(!gPreviewOnly)[NSUserDefaults.standardUserDefaults setInteger:0 forKey:kDisabledFeaturesPreference];
    [self refreshSettingsPanel];
}
- (void)showAbout:(id)sender {
    (void)sender;NSAlert *a=[NSAlert new];a.messageText=@"TabSwitch Lite";
    NSString *v=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]?:@"0.4.1";
    a.informativeText=[NSString stringWithFormat:@"版本 %@\n原生 macOS 快捷键工具。\n无网络请求、遥测、键盘内容记录或后台服务。\n开源许可证：MIT。",v];
    [a addButtonWithTitle:@"好"];[a runModal];
}
- (void)detectKeyboard:(id)sender {
    (void)sender;
    [NSApp activateIgnoringOtherApps:YES];
    NSAlert *a=[NSAlert new];a.messageText=@"检测键盘映射";
    a.informativeText=@"依次单独按下并松开键帽 Ctrl、Win、Alt。仅检测本窗口的修饰键，不记录普通按键，也不修改系统设置。";
    [a addButtonWithTitle:@"完成"];[a addButtonWithTitle:@"键盘设置…"];
    NSView *area=[[NSView alloc] initWithFrame:NSMakeRect(0,0,330,110)];
    NSArray *names=@[@"Ctrl → ⌘ Command",@"Win → ⌥ Option",@"Alt → ⌃ Control"];
    NSArray *expected=@[@(NSEventModifierFlagCommand),@(NSEventModifierFlagOption),@(NSEventModifierFlagControl)];
    NSMutableArray<NSTextField*> *vals=[NSMutableArray new];
    for(NSUInteger i=0;i<3;i++){
        [area addSubview:TSLLabel(names[i],13,NSFontWeightMedium,NSColor.labelColor,NSMakeRect(0,82-i*30,190,22))];
        NSTextField *val=TSLLabel(i==0?@"请按下":@"等待",13,NSFontWeightMedium,NSColor.secondaryLabelColor,NSMakeRect(192,82-i*30,138,22));
        val.alignment=NSTextAlignmentRight;[vals addObject:val];[area addSubview:val];
    }
    a.accessoryView=area;
    __block NSUInteger step=0;__block BOOL ready=YES;
    NSEventModifierFlags mask=NSEventModifierFlagCommand|NSEventModifierFlagOption|NSEventModifierFlagControl|NSEventModifierFlagShift;
    id monitor=[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^NSEvent*(NSEvent *e){
        if(NSApp.modalWindow!=a.window||!NSApp.active)return e;
        NSEventModifierFlags flags=e.modifierFlags&mask;
        if(!flags){ready=YES;return e;}
        if(step>=3||!ready||(flags&(flags-1)))return e;
        ready=NO;
        NSString *actual=flags==NSEventModifierFlagCommand?@"⌘ Command":flags==NSEventModifierFlagOption?@"⌥ Option":flags==NSEventModifierFlagControl?@"⌃ Control":@"⇧ Shift";
        BOOL ok=flags==[expected[step] unsignedIntegerValue];
        vals[step].stringValue=[NSString stringWithFormat:@"%@ %@",ok?@"✓":@"✕",actual];
        vals[step].textColor=ok?NSColor.systemGreenColor:NSColor.systemOrangeColor;
        step++;if(step<3)vals[step].stringValue=@"请按下";
        return e;
    }];
    NSModalResponse response=[a runModal];if(monitor)[NSEvent removeMonitor:monitor];
    if(response==NSAlertSecondButtonReturn)[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Keyboard-Settings.extension"]];
}
- (void)refreshCutIndicator {
    if(!_status)return;
    NSImage *image=_cutArmed?_statusCutImage:_statusNormalImage;
    _status.button.image=image;
    _status.button.imagePosition=image?NSImageOnly:NSNoImage;
    _status.button.title=image?@"":(_cutArmed?@"✂":@"⇥");
    _status.button.accessibilityLabel=_cutArmed?@"TabSwitch Lite，文件剪切待移动":@"TabSwitch Lite";
    _status.button.toolTip=_cutArmed?@"TabSwitch Lite · 文件已剪切，访达中 Ctrl+V 移动":(_enabled?@"TabSwitch Lite · 已启用":@"TabSwitch Lite · 已暂停");
}
- (void)menuWillOpen:(NSMenu *)menu {
    (void)menu;
    if(_cutArmed&&NSPasteboard.generalPasteboard.changeCount!=_cutChangeCount)[self disarmCut];
    [self refreshCutIndicator];
}
- (void)applicationDidBecomeActive:(NSNotification *)notification {(void)notification;[self refreshSettingsPanel];}
- (void)showState:(NSString *)text enabled:(BOOL)enabled {
    _state.title=text; _enable.title=enabled?@"暂停":@"启用";
    _status.button.toolTip=[@"TabSwitch Lite · " stringByAppendingString:text];[self refreshSettingsPanel];
}
- (void)postFlags:(CGEventTapProxy)proxy key:(CGKeyCode)key flags:(CGEventFlags)flags {
    CGEventRef event=CGEventCreateKeyboardEvent(NULL,key,true);
    if(!event)return;
    CGEventSetType(event,kCGEventFlagsChanged);
    CGEventSetFlags(event,flags);
    CGEventSetIntegerValueField(event,kCGEventSourceUserData,kSyntheticMarker);
    if(proxy) CGEventTapPostEvent(proxy,event); else CGEventPost(kCGSessionEventTap,event);
    CFRelease(event);
}
- (void)releaseSwitch:(CGEventTapProxy)proxy restoringControl:(BOOL)restoreControl {
    if(!_switchActive)return;
    _switchActive=NO;
    CGEventFlags realFlags=_lastFlags;
    // Never send an up transition for a Command which the physical keyboard still holds.
    if(!PhysicalCommandOwnsSyntheticSide(realFlags,_rightModifier))
        [self postFlags:proxy key:_rightModifier?kRightCommand:kLeftCommand flags:realFlags&~kControlBits];
    // After Escape, the real ALT/Control may still be held; restore its original state
    // before passing any further input or starting another complete gesture.
    if(restoreControl && (realFlags&kCGEventFlagMaskControl)){
        BOOL right=(realFlags&NX_DEVICERCTLKEYMASK)!=0 && !(realFlags&NX_DEVICELCTLKEYMASK);
        [self postFlags:proxy key:right?62:59 flags:realFlags];
    }
}
- (void)releaseSwitch:(CGEventTapProxy)proxy {
    [self releaseSwitch:proxy restoringControl:NO];
}
- (void)stop {
    _restoreGeneration++;
    [self releaseSwitch:NULL];
    _browserTabHeld=NO; _enabled=NO;
    _winEHeld=_winDHeld=_cutKeyHeld=_moveKeyHeld=_cutArmed=_cutPending=NO;_cutGeneration++;[self refreshCutIndicator];
    if(_tap){CGEventTapEnable(_tap,false);}
    if(_source){CFRunLoopRemoveSource(CFRunLoopGetMain(),_source,kCFRunLoopCommonModes);CFRelease(_source);_source=NULL;}
    if(_tap){CFMachPortInvalidate(_tap);CFRelease(_tap);_tap=NULL;}
    [self showState:@"当前：暂停" enabled:NO];
}
- (void)requestPermission:(id)sender {
    (void)sender;
    NSDictionary *options=@{(__bridge NSString*)kAXTrustedCheckOptionPrompt:@YES};
    BOOL allowed=AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    if(!_enabled)[self showState:allowed?@"已授权，仍处于暂停":@"等待辅助功能授权" enabled:NO];
}
- (void)toggle:(id)sender {
    (void)sender;
    if(gPreviewOnly)return;
    if(_enabled){[self stop];return;}
    // User grants Accessibility through System Settings; never change TCC/SIP programmatically.
    NSDictionary *options=@{(__bridge NSString*)kAXTrustedCheckOptionPrompt:@YES};
    if(!AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options)){
        [self showState:@"等待辅助功能授权" enabled:NO];return;
    }
    CGEventMask mask=CGEventMaskBit(kCGEventKeyDown)|CGEventMaskBit(kCGEventKeyUp)|CGEventMaskBit(kCGEventFlagsChanged);
    _tap=CGEventTapCreate(kCGSessionEventTap,kCGHeadInsertEventTap,kCGEventTapOptionDefault,mask,HandleEvent,(__bridge void*)self);
    if(!_tap){[self showState:@"无法启动（检查输入监控授权）" enabled:NO];return;}
    _source=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,_tap,0);
    if(!_source){[self stop];return;}
    CFRunLoopAddSource(CFRunLoopGetMain(),_source,kCFRunLoopCommonModes);
    CGEventTapEnable(_tap,true);_enabled=YES;
    [self showState:@"当前：已启用" enabled:YES];
}
- (void)restoreSelectedPID:(pid_t)pid generation:(uint64_t)generation sameApp:(BOOL)sameApp {
    uint64_t activation=_activationGeneration;
    dispatch_async(_restoreQueue,^{
        @autoreleasepool {
            BOOL (^stillSelected)(void)=^BOOL{
                __block BOOL match=NO;
                dispatch_sync(dispatch_get_main_queue(),^{
                    match=self->_enabled&&!self->_switchActive&&generation==self->_restoreGeneration&&
                        activation==self->_activationGeneration&&
                        NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==pid;
                });
                return match;
            };
            TSLRestoreResult result=sameApp?TSLRestoreClosedWindow(pid,stillSelected):TSLRestoreWindow(pid,stillSelected);
            if(result==TSLRestoreNeedsReopen){
                dispatch_async(dispatch_get_main_queue(),^{
                    TSLRequestReopen(pid,^BOOL{
                        return self->_enabled&&!self->_switchActive&&generation==self->_restoreGeneration&&
                            activation==self->_activationGeneration&&
                            NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==pid;
                    });
                });
            }
        }
    });
}
- (void)awaitSelectedApp:(uint64_t)generation source:(pid_t)source begin:(NSTimeInterval)begin attempt:(NSUInteger)attempt {
    if(!_enabled || ![self featureEnabled:TSLWindowRestore] || _switchActive || generation!=_restoreGeneration || _switchCancelled)return;
    NSRunningApplication *front=NSWorkspace.sharedWorkspace.frontmostApplication;
    pid_t pid=front.processIdentifier;
    if(pid>0&&pid!=source&&front.activationPolicy==NSApplicationActivationPolicyRegular&&
       _lastActivationPID==pid&&_lastActivationTime>=begin){
        [self restoreSelectedPID:pid generation:generation sameApp:NO];
        return;
    }
    // Activation notifications can arrive before the native switcher has finished.
    if(attempt<kLastRestoreAttempt)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(120*NSEC_PER_MSEC)),dispatch_get_main_queue(),^{
        [self awaitSelectedApp:generation source:source begin:begin attempt:attempt+1];
    });
}
- (void)scheduleWindowRestore {
    if(![self featureEnabled:TSLWindowRestore]||![self featureEnabled:TSLAppSwitch]||_switchCancelled||_switchSourcePID<=0)return;
    uint64_t generation=_restoreGeneration;pid_t source=_switchSourcePID;NSTimeInterval begin=_switchStart;
    uint64_t startActivation=_switchStartActivation;
    // Same-app reselection does not necessarily send an activation notification.
    // Probe only once, never synchronously in the keyboard event tap. If a different
    // app activates before its second AX check, all pending same-app work cancels.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(60*NSEC_PER_MSEC)),dispatch_get_main_queue(),^{
        if(!self->_enabled||![self featureEnabled:TSLWindowRestore]||self->_switchActive||
           generation!=self->_restoreGeneration||self->_switchCancelled)return;
        NSRunningApplication *front=NSWorkspace.sharedWorkspace.frontmostApplication;
        if(SameAppReopenCandidate(front.processIdentifier,source,front.activationPolicy==NSApplicationActivationPolicyRegular,
                                  self->_activationGeneration,startActivation,0))
            [self restoreSelectedPID:source generation:generation sameApp:YES];
    });
    // Preserve ordinary app activation polling unchanged.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(120*NSEC_PER_MSEC)),dispatch_get_main_queue(),^{
        [self awaitSelectedApp:generation source:source begin:begin attempt:0];
    });
}
- (BOOL)finderFileContext:(BOOL)needSelection {
    return _finder&&FinderFileContext(_frontmostPID,needSelection);
}
- (void)disarmCut {
    _cutGeneration++;_cutArmed=NO;_cutPending=NO;[self refreshCutIndicator];
}
- (void)startFileCut {
    [self disarmCut];
    uint64_t generation=_cutGeneration; pid_t source=_frontmostPID;
    NSInteger old=NSPasteboard.generalPasteboard.changeCount;
    _cutPending=YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        if(!self->_enabled||generation!=self->_cutGeneration)return;
        if(!self->_finder||self->_frontmostPID!=source||![self finderFileContext:YES]||!FinderPressEdit(source,@"c",0)){
            NSLog(@"Finder cut: native copy unavailable");[self disarmCut];NSBeep();return;
        }
        // Native copy must produce a new file clipboard; no file data are read.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,120*NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
            if(!self->_enabled||generation!=self->_cutGeneration)return;
            self->_cutPending=NO;
            NSPasteboard *pb=NSPasteboard.generalPasteboard;
            NSInteger now=pb.changeCount;
            if(now!=old&&HasFilePasteboard(pb)&&pb.changeCount==now){
                self->_cutArmed=YES;self->_cutChangeCount=now;[self refreshCutIndicator];
            }else{NSLog(@"Finder cut: clipboard did not become a new file clipboard");[self disarmCut];NSBeep();}
        });
    });
}
- (BOOL)canMoveFiles {
    NSPasteboard *pb=NSPasteboard.generalPasteboard;
    return _cutArmed&&pb.changeCount==_cutChangeCount&&HasFilePasteboard(pb)&&pb.changeCount==_cutChangeCount;
}
- (void)moveFilesNative {
    pid_t destination=_frontmostPID; NSInteger count=_cutChangeCount;
    [self disarmCut];
    uint64_t generation=_cutGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        if(!self->_enabled||generation!=self->_cutGeneration)return;
        NSPasteboard *pb=NSPasteboard.generalPasteboard;
        if(!self->_finder||self->_frontmostPID!=destination||pb.changeCount!=count||!HasFilePasteboard(pb)||
           ![self finderFileContext:NO]||pb.changeCount!=count||!FinderPressEdit(destination,@"v",2)){
            NSLog(@"Finder move: native move unavailable");NSBeep();
        }
    });
}
- (void)openFinder {
    dispatch_async(dispatch_get_main_queue(),^{
        if(!self->_enabled||![self featureEnabled:TSLOpenFinder])return;
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES]];
    });
}
- (void)showDesktopNative {
    // Launch Apple's own Mission Control Show Desktop entry point.
    // The native app accepts argument 1; verified on this Mac without remapping F11.
    // Dispatch outside the event tap and never wait for the transient launcher.
    dispatch_async(dispatch_get_main_queue(), ^{
        if(!self->_enabled||![self featureEnabled:TSLShowDesktop])return;
        NSTask *task=[[NSTask alloc] init];
        task.executableURL=[NSURL fileURLWithPath:@"/usr/bin/open"];
        task.arguments=@[@"-a",@"/System/Applications/Mission Control.app",@"--args",@"1"];
        NSError *error=nil;
        if(![task launchAndReturnError:&error])NSLog(@"Show Desktop launch failed: %@",error.localizedDescription);
    });
}
- (CGEventRef)extraShortcut:(CGEventRef)event type:(CGEventType)type flags:(CGEventFlags)flags {
    CGKeyCode key=(CGKeyCode)CGEventGetIntegerValueField(event,kCGKeyboardEventKeycode);
    if(type==kCGEventKeyUp){
        if(key==kE&&_winEHeld){_winEHeld=NO;return NULL;}
        if(key==kD&&_winDHeld){_winDHeld=NO;return NULL;}
        if(key==kX&&_cutKeyHeld){_cutKeyHeld=NO;return NULL;}
        if(key==kV&&_moveKeyHeld){_moveKeyHeld=NO;return NULL;}
        return event;
    }
    if(type!=kCGEventKeyDown)return event;
    BOOL repeat=CGEventGetIntegerValueField(event,kCGKeyboardEventAutorepeat)!=0;
    if(repeat&&((key==kE&&_winEHeld)||(key==kD&&_winDHeld)||(key==kX&&_cutKeyHeld)||(key==kV&&_moveKeyHeld)))return NULL;
    if([self featureEnabled:TSLOpenFinder]&&key==kE&&ExactNoShift(flags,kCGEventFlagMaskAlternate)){
        if(!_winEHeld&&!repeat)[self openFinder];
        _winEHeld=YES;return NULL;
    }
    if([self featureEnabled:TSLShowDesktop]&&key==kD&&ExactNoShift(flags,kCGEventFlagMaskAlternate)){
        if(!_winDHeld&&!repeat)[self showDesktopNative];
        _winDHeld=YES;return NULL;
    }
    if(![self featureEnabled:TSLFileCut])return event;
    if(key==kEsc&&_finder)[self disarmCut];
    if(key==kC&&ExactNoShift(flags,kCGEventFlagMaskCommand))[self disarmCut];
    if(key==kX&&ExactNoShift(flags,kCGEventFlagMaskCommand)){
        if(_cutKeyHeld||repeat)return _cutKeyHeld?NULL:event;
        [self disarmCut];
        if([self finderFileContext:YES]){
            _cutKeyHeld=YES;[self startFileCut];return NULL;
        }
        return event;
    }
    if(key==kV&&ExactNoShift(flags,kCGEventFlagMaskCommand)){
        if(_moveKeyHeld)return NULL;
        if(!repeat&&_cutPending&&[self finderFileContext:NO]){_moveKeyHeld=YES;NSBeep();return NULL;}
        if(!repeat&&[self canMoveFiles]&&[self finderFileContext:NO]){
            _moveKeyHeld=YES;[self moveFilesNative];return NULL;
        }
        return event;
    }
    return event;
}
- (CGEventRef)event:(CGEventRef)event type:(CGEventType)type proxy:(CGEventTapProxy)proxy {
    if(type==kCGEventTapDisabledByTimeout||type==kCGEventTapDisabledByUserInput){
        // Fail open rather than silently continuing with a potentially stuck modifier.
        [self releaseSwitch:NULL]; _browserTabHeld=NO;_enabled=NO;
        dispatch_async(dispatch_get_main_queue(),^{[self stop];[self showState:@"系统已停用拦截，重新启用即可" enabled:NO];});
        return event;
    }
    if(!_enabled || !event || CGEventGetIntegerValueField(event,kCGEventSourceUserData)==kSyntheticMarker)return event;
    CGEventFlags flags=CGEventGetFlags(event); _lastFlags=flags;
    if(_status&&_cutArmed&&type==kCGEventKeyDown&&NSPasteboard.generalPasteboard.changeCount!=_cutChangeCount)[self disarmCut];
    // Deliver Escape with the synthetic Command still held so the native switcher cancels.
    // On the next input event, end the cancelled gesture *before* translating that event.
    if(_switchActive && _switchCancelled)[self releaseSwitch:proxy restoringControl:YES];
    if(_switchActive){
        if(type==kCGEventKeyDown&&CGEventGetIntegerValueField(event,kCGKeyboardEventKeycode)==53)_switchCancelled=YES;
        if(!(flags&kCGEventFlagMaskControl)){
            if(type==kCGEventFlagsChanged){
                _switchActive=NO;
                // If a real Command on the same side is held, there is no Command-up
                // transition to send. Preserve the original physical Control-up event.
                if(!PhysicalCommandOwnsSyntheticSide(flags,_rightModifier)){
                    CGEventSetIntegerValueField(event,kCGKeyboardEventKeycode,_rightModifier?kRightCommand:kLeftCommand);
                    CGEventSetFlags(event,flags&~kControlBits);
                }
                // A real Command still held may keep the native switcher open. Do not
                // identify a selection prematurely; native keyboard input remains intact.
                if(!(flags&kCGEventFlagMaskCommand))[self scheduleWindowRestore];
            }else [self releaseSwitch:proxy];
            return event;
        }
        // Only during the actively held ALT+Tab gesture: keep native switcher's synthetic Command pressed.
        CGEventSetFlags(event,AsCommand(flags,_rightModifier));
        return event;
    }
    if(type!=kCGEventKeyDown && type!=kCGEventKeyUp)return event;
    if(CGEventGetIntegerValueField(event,kCGKeyboardEventKeycode)!=kTab)return [self extraShortcut:event type:type flags:flags];
    if(type==kCGEventKeyUp){
        if(_browserTabHeld){_browserTabHeld=NO;CGEventSetFlags(event,AsControl(flags));}
        return event;
    }
    if([self featureEnabled:TSLAppSwitch]&&ExactGesture(flags,kCGEventFlagMaskControl)){
        // Physical ALT is logical Control under the user's original macOS modifier mapping.
        _browserTabHeld=NO;
        _switchCancelled=NO;_restoreGeneration++;_switchSourcePID=_frontmostPID;_switchStartActivation=_activationGeneration;_switchStart=NSProcessInfo.processInfo.systemUptime;
        _rightModifier=(flags&NX_DEVICERCTLKEYMASK)!=0 && !(flags&NX_DEVICELCTLKEYMASK);
        [self postFlags:proxy key:_rightModifier?62:59 flags:WithoutControlCommand(flags)];
        [self postFlags:proxy key:_rightModifier?kRightCommand:kLeftCommand flags:AsCommand(flags,_rightModifier)];
        _switchActive=YES;
        CGEventSetFlags(event,AsCommand(flags,_rightModifier));
        return event;
    }
    if(([self featureEnabled:TSLBrowserTabs]||(_browserTabHeld&&CGEventGetIntegerValueField(event,kCGKeyboardEventAutorepeat)))&&_chrome && ExactGesture(flags,kCGEventFlagMaskCommand)){
        _browserTabHeld=YES;
        CGEventSetFlags(event,AsControl(flags));
        return event;
    }
    return event;
}
- (void)quit:(id)sender { (void)sender; [self stop]; [NSApp terminate:nil]; }
- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;[self stop];
    if(_activationObserver)[NSWorkspace.sharedWorkspace.notificationCenter removeObserver:_activationObserver];
}
@end

static int selfTest(void) {
    CGEventFlags cmd=kCGEventFlagMaskCommand|NX_DEVICELCMDKEYMASK;
    CGEventFlags ctl=kCGEventFlagMaskControl|NX_DEVICELCTLKEYMASK;
    CGEventFlags shift=kCGEventFlagMaskShift|NX_DEVICELSHIFTKEYMASK;
    if(!ExactGesture(cmd,kCGEventFlagMaskCommand)||!ExactGesture(cmd|shift,kCGEventFlagMaskCommand)) return 1;
    if(ExactGesture(cmd|kCGEventFlagMaskAlternate,kCGEventFlagMaskCommand))return 2;
    if(ExactGesture(cmd|ctl,kCGEventFlagMaskCommand)||ExactGesture(cmd|kCGEventFlagMaskSecondaryFn,kCGEventFlagMaskCommand))return 3;
    if(AsControl(cmd|shift)!=(ctl|shift)||AsCommand(ctl|shift,NO)!=(cmd|shift))return 4;
    if(WithoutControlCommand(cmd|shift)!=shift)return 5;
    if(!IsChrome(@"com.google.Chrome")||IsChrome(@"com.apple.finder"))return 6;
    if(!ExactNoShift(kCGEventFlagMaskAlternate,kCGEventFlagMaskAlternate)||ExactNoShift(kCGEventFlagMaskAlternate|shift,kCGEventFlagMaskAlternate)||!IsFinder(@"com.apple.finder"))return 7;
    int restore=TSLWindowPolicySelfTest();if(restore)return restore;
    puts("PASS: exact modifier match, translation, Shift preservation, Chrome scope, safe minimized-window policy");return 0;
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        if(argc>1 && !strcmp(argv[1],"--self-test"))return selfTest();
        if(argc>1 && !strcmp(argv[1],"--permission-check")){printf("Accessibility=%d InputMonitoring=%d\n",AXIsProcessTrusted(),CGPreflightListenEventAccess());return 0;}
        gAutoEnable=argc>1 && !strcmp(argv[1],"--enable-test");
        gPreviewOnly=argc>1 && !strcmp(argv[1],"--preview-settings");
        gPreviewLight=gPreviewOnly&&argc>2&&!strcmp(argv[2],"--light");
        NSApplication *app=[NSApplication sharedApplication];
        __attribute__((objc_precise_lifetime)) TabSwitch *delegate=[TabSwitch new];app.delegate=delegate;[app run];
    }return 0;
}
