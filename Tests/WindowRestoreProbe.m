#import "../Sources/WindowRestore.h"
#include <unistd.h>
static BOOL counts(pid_t pid,int *total,int *mini){
 *total=0;*mini=0;AXUIElementRef app=AXUIElementCreateApplication(pid);
 CFTypeRef v=NULL;AXError err=AXUIElementCopyAttributeValue(app,kAXWindowsAttribute,&v);CFRelease(app);
 if(err||!v||CFGetTypeID(v)!=CFArrayGetTypeID()){if(v)CFRelease(v);return NO;}
 CFArrayRef a=(CFArrayRef)v;*total=(int)CFArrayGetCount(a);
 for(CFIndex i=0;i<*total;i++){
  CFTypeRef m=NULL;if(AXUIElementCopyAttributeValue((AXUIElementRef)CFArrayGetValueAtIndex(a,i),kAXMinimizedAttribute,&m)!=kAXErrorSuccess||!m||CFGetTypeID(m)!=CFBooleanGetTypeID()){if(m)CFRelease(m);CFRelease(a);return NO;}
  if(CFBooleanGetValue((CFBooleanRef)m))(*mini)++;
  CFRelease(m);
 }
 CFRelease(a);return YES;
}
int main(int argc,char **argv){@autoreleasepool{
 if(argc!=4&&argc!=5)return 2;pid_t pid=atoi(argv[1]);int n=atoi(argv[2]),m=atoi(argv[3]);
 NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
 if(![app.bundleIdentifier isEqualToString:@"org.tabswitchlite.TabSwitchLite.WindowHarness"])return 3;
 if(!AXIsProcessTrusted()){puts("No test harness accessibility permission");return 4;}
 int beforeN=-1,beforeM=-1,afterN=-1,afterM=-1;
 for(int i=0;i<30;i++){if(counts(pid,&beforeN,&beforeM)&&beforeN==n&&beforeM==m)break;usleep(100000);}
 printf("fixture before=%d windows/%d minimized expected=%d/%d\n",beforeN,beforeM,n,m);
 if(beforeN!=n||beforeM!=m)return 5;
 BOOL closedOnly=argc==5&&strcmp(argv[4],"closed-only")==0;
 if((closedOnly?TSLRestoreClosedWindow(pid,^BOOL{return NO;}):TSLRestoreWindow(pid,^BOOL{return NO;}))!=TSLRestoreSkipped)return 6;
 // An activation after the first successful zero-window check must cancel reopening.
 if(closedOnly&&n==0){
   __block int checks=0;
   if(TSLRestoreClosedWindow(pid,^BOOL{return ++checks<3;})!=TSLRestoreSkipped)return 15;
 }
 TSLRestoreResult result=closedOnly?TSLRestoreClosedWindow(pid,^BOOL{return YES;}):TSLRestoreWindow(pid,^BOOL{return YES;});
 if(n==0){
   if(result!=TSLRestoreNeedsReopen)return 10;
   if(TSLRequestReopen(pid,^BOOL{return NO;}))return 11;
   if(!TSLRequestReopen(pid,^BOOL{return YES;}))return 12;
 }
 for(int i=0;i<10;i++)[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
 if(!counts(pid,&afterN,&afterM))return 7;
 printf("result=%ld after=%d windows/%d minimized\n",(long)result,afterN,afterM);
 if(n==0)return (afterN==1&&afterM==0)?0:13;
 if(closedOnly)return (result==TSLRestoreSkipped&&afterN==n&&afterM==m)?0:14;
 return (n==m&&n>0)?(result==TSLRestoreSuccess&&afterN==n&&afterM==m-1?0:8):(result==TSLRestoreSkipped&&afterN==n&&afterM==m?0:9);
} }
