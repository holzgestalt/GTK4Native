#import <AppKit/AppKit.h>
#import "GTK4NativeWindow.h"
#import "GTK4NativeControls.h"
#import "GTK4NativeView.h"
#import "GTK4NativeCustomView.h"

/* Views a scene can't show natively, as in Glyphs' font window (a button
   with a menu, a highlight-mode matrix, a field with its own formatter), are
   drawn by AppKit inside the scene; their containers and siblings stay
   native. */

#import <objc/runtime.h>

#define CHECK(value, message) NSCAssert((value), (message))

@interface LabelFormatter : NSFormatter
@end
@implementation LabelFormatter
- (NSString *)stringForObjectValue:(id)value { return [value description]; }
- (BOOL)getObjectValue:(id *)value forString:(NSString *)string errorDescription:(NSString **)error
{ *value=string; return YES; }
@end

@interface FrameDocument : NSView
@end
@implementation FrameDocument
- (void)setFrame:(NSRect)frame
{
  [super setFrame:frame];
  [self.subviews.firstObject setFrameOrigin:NSMakePoint(7,11)];
}
- (void)setFrameSize:(NSSize)size
{
  [self setFrame:NSMakeRect(NSMinX(self.frame),NSMinY(self.frame),size.width,size.height)];
}
@end

static long asks;
static IMP supports;
static BOOL countedAsk(id self, SEL _cmd, NSView *view)
{ asks++; return ((BOOL(*)(id,SEL,NSView *))supports)(self,_cmd,view); }

static void pump(double seconds)
{
  NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while ([end timeIntervalSinceNow] > 0) {
    for (int i=0;i<64 && g_main_context_pending(NULL);i++) g_main_context_iteration(NULL,FALSE);
    NSEvent *event = [NSApp nextEventMatchingMask:NSAnyEventMask
      untilDate:[NSDate dateWithTimeIntervalSinceNow:.005] inMode:NSDefaultRunLoopMode dequeue:YES];
    if (event) [NSApp sendEvent:event];
    [NSApp updateWindows];
  }
}

int main(int argc, char **argv)
{
  NSAutoreleasePool *pool=[NSAutoreleasePool new];
  setvbuf(stdout,NULL,_IOLBF,0);
  [NSApplication sharedApplication];
  NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(100,100,500,300)
    styleMask:NSTitledWindowMask|NSResizableWindowMask backing:NSBackingStoreBuffered defer:NO];
  NSView *content=[window contentView];

  NSSplitView *split=[[[NSSplitView alloc] initWithFrame:NSMakeRect(0,0,500,300)] autorelease];
  [split setVertical:YES];
  [split setAutoresizingMask:NSViewWidthSizable|NSViewHeightSizable];
  NSView *left=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,200,300)] autorelease];
  NSView *right=[[[NSView alloc] initWithFrame:NSMakeRect(201,0,299,300)] autorelease];
  [split addSubview:left]; [split addSubview:right];
  [content addSubview:split];

  NSTextField *plain=[[[NSTextField alloc] initWithFrame:NSMakeRect(10,260,180,24)] autorelease];
  [left addSubview:plain];
  NSButton *menuButton=[[[NSButton alloc] initWithFrame:NSMakeRect(10,10,80,24)] autorelease];
  [menuButton setTitle:@"Menu"];
  NSMenu *menu=[[[NSMenu alloc] initWithTitle:@"Menu"] autorelease];
  [menu addItemWithTitle:@"One" action:NULL keyEquivalent:@""];
  [menuButton setMenu:menu];
  [left addSubview:menuButton];

  NSMatrix *matrix=[[[NSMatrix alloc] initWithFrame:NSMakeRect(10,200,120,20) mode:NSHighlightModeMatrix
    cellClass:[NSButtonCell class] numberOfRows:1 numberOfColumns:4] autorelease];
  [right addSubview:matrix];
  NSTextField *formatted=[[[NSTextField alloc] initWithFrame:NSMakeRect(10,160,120,24)] autorelease];
  [formatted setFormatter:[[LabelFormatter new] autorelease]];
  [formatted setStringValue:@"label"];
  [right addSubview:formatted];
  NSButton *button=[[[NSButton alloc] initWithFrame:NSMakeRect(10,10,80,24)] autorelease];
  [button setTitle:@"Plain"];
  [right addSubview:button];

  CHECK([GTK4NativeView supportsView:split], @"islands keep the split view native");

  [window makeKeyAndOrderFront:nil]; pump(1);
  GTK4NativeWindowDecorationView *host=(id)[content superview];
  GTK4NativeControls *peers=host->_nativeControls;

  GtkWidget *nativePlain=[peers widgetForView:plain], *nativeButton=[peers widgetForView:button];
  CHECK(nativePlain && !GTK4NativeIsCustomView(nativePlain), @"the plain field is a GTK widget");
  CHECK(nativeButton && GTK_IS_BUTTON(nativeButton), @"the plain button is a GtkButton");
  GtkWidget *islandMenu=[peers widgetForView:menuButton], *islandMatrix=[peers widgetForView:matrix],
    *islandField=[peers widgetForView:formatted];
  CHECK(GTK4NativeIsCustomView(islandMenu), @"the button with a menu is drawn by AppKit");
  CHECK(GTK4NativeIsCustomView(islandMatrix), @"the highlight-mode matrix is drawn by AppKit");
  CHECK(GTK4NativeIsCustomView(islandField), @"the field with its own formatter is drawn by AppKit");
  CHECK(gtk_widget_get_mapped(islandMenu) && gtk_widget_get_mapped(islandMatrix) && gtk_widget_get_mapped(islandField),
    @"the islands are shown");
  CHECK(gtk_widget_get_width(islandMatrix)==120 && gtk_widget_get_height(islandMatrix)==20, @"an island has its view's size");

  // Editing the formatted field puts the field editor into it: an AppKit
  // subview of the island, which keeps the scene as it is.
  [window makeFirstResponder:formatted]; pump(.5);
  CHECK([formatted currentEditor]!=nil, @"the island field is being edited");
  CHECK(gtk_root_get_focus(gtk_widget_get_root(islandField))==islandField, @"GTK sends the keys to the island");
  CHECK([peers widgetForView:formatted]==islandField && [peers widgetForView:plain]==nativePlain,
    @"editing in an island builds nothing again");

  // A grid of items, as Glyphs' font view, whose items hold views that are
  // islands themselves: AppKit draws it as a whole, and an update of the
  // window doesn't go through its items.
  [window makeFirstResponder:nil];
  NSScrollView *scroll=[[[NSScrollView alloc] initWithFrame:NSMakeRect(150,40,140,110)] autorelease];
  [scroll setHasVerticalScroller:YES];
  // Framework containers also override both frame setters. Keep their adapters.
  NSBox *box=[[[NSBox alloc] initWithFrame:NSMakeRect(0,0,120,150)] autorelease];
  [scroll setDocumentView:box];
  CHECK([GTK4NativeView supportsView:box], @"a standard box document stays native");
  // Even a small document that places its own items keeps them in one island.
  FrameDocument *document=[[[FrameDocument alloc] initWithFrame:NSMakeRect(0,0,120,150)] autorelease];
  NSTextField *label=[[[NSTextField alloc] initWithFrame:NSMakeRect(0,0,60,24)] autorelease];
  [document addSubview:label];
  [scroll setDocumentView:document];
  [right addSubview:scroll];
  [document setFrameSize:NSMakeSize(120,160)];
  pump(.5);
  CHECK(GTK4NativeIsCustomView([peers widgetForView:document]), @"the document is one island");
  CHECK([peers widgetForView:label]==NULL, @"the document owns its items");
  CHECK(NSEqualPoints(label.frame.origin,NSMakePoint(7,11)), @"the document's item frame survives GTK placement");
  CHECK([peers widgetForView:plain]==nativePlain, @"the sidebar stays native");
  [scroll removeFromSuperview];
  NSView *grid=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,120,1500)] autorelease];
  for (int i=0;i<150;i++) {
    NSView *item=[[[NSView alloc] initWithFrame:NSMakeRect(0,i*10,120,10)] autorelease];
    NSTextField *name=[[[NSTextField alloc] initWithFrame:NSMakeRect(0,0,60,10)] autorelease];
    [name setFormatter:[[LabelFormatter new] autorelease]];
    [item addSubview:name];
    [name setTranslatesAutoresizingMaskIntoConstraints:NO];
    [[name.leadingAnchor constraintEqualToAnchor:item.leadingAnchor constant:8] setActive:YES];
    [[name.widthAnchor constraintEqualToConstant:50] setActive:YES];
    [item addSubview:[[[NSView alloc] initWithFrame:NSMakeRect(60,0,60,10)] autorelease]];
    [grid addSubview:item];
  }
  [scroll setDocumentView:grid];
  [right addSubview:scroll];
  pump(.5);
  CHECK(GTK4NativeIsCustomView([peers widgetForView:grid]), @"a grid of many items is drawn by AppKit");
  CHECK([peers widgetForView:[[grid subviews] objectAtIndex:0]]==NULL, @"its items have no widgets");
  // The items have independent constraints. The grid keeps its document
  // extent and only the visible items need a layout pass.
  NSView *visibleItem=nil;
  for (NSView *item in grid.subviews) {
    if (NSIntersectsRect(grid.visibleRect,item.frame)) {
      visibleItem=item;
      break;
    }
  }
  CHECK(visibleItem!=nil, @"a grid item is visible");
  NSView *name=visibleItem.subviews[0];
  CHECK(NSMinX(name.frame)==8 && NSWidth(name.frame)==50, @"the visible item lays out its own label");
  NSLayoutConstraint *inset=visibleItem.constraints[0];
  inset.constant=12;
  pump(.3);
  CHECK(NSMinX(name.frame)==12, @"changing a visible item's inset invalidates its own layout");
  CHECK(NSHeight(grid.frame)==1500, @"the item's constraints leave the grid's document extent alone");
  Class bridge=[GTK4NativeView class];
  supports=method_setImplementation(class_getClassMethod(bridge,@selector(supportsView:)),(IMP)countedAsk);
  [peers update];
  method_setImplementation(class_getClassMethod(bridge,@selector(supportsView:)),supports);
  printf("one update checks %ld views\n",asks);
  CHECK(asks<50, @"an update doesn't check the grid's items");

  printf("island tests passed\n");
  [pool release];
  return 0;
}
