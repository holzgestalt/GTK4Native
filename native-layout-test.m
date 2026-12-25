#import <AppKit/AppKit.h>
#import "GTK4NativeWindow.h"
#import "GTK4NativeControls.h"
#import "GTK4NativeView.h"
#import "GTK4NativeCustomView.h"

/* Layout that GTK owns, as in Glyphs' font window: a view with no layout of
   its own fills the placeholder it is the only view of; a split view's
   divider stops at a pane's largest size; and AppKit still lays out what is
   inside an island, which GTK places, by autoresizing and by constraints. */

#define CHECK(value, message) NSCAssert((value), (message))

@interface IslandItem : NSView
{
@public
  CGFloat preferredWidth;
  NSUInteger layouts;
}
@end

@implementation IslandItem
- (NSSize)intrinsicContentSize
{
  return NSMakeSize(preferredWidth,NSViewNoIntrinsicMetric);
}
- (void)layout
{
  layouts++;
  [super layout];
}
@end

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
  NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(100,100,600,400)
    styleMask:NSTitledWindowMask|NSResizableWindowMask backing:NSBackingStoreBuffered defer:NO];
  NSView *content=[window contentView];

  NSSplitView *outer=[[[NSSplitView alloc] initWithFrame:NSMakeRect(0,0,600,400)] autorelease];
  [outer setVertical:YES];
  [outer setAutoresizingMask:NSViewWidthSizable|NSViewHeightSizable];
  NSView *main=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,480,400)] autorelease];
  NSView *inspector=[[[NSView alloc] initWithFrame:NSMakeRect(481,0,119,400)] autorelease];
  [outer addSubview:main]; [outer addSubview:inspector];
  [content addSubview:outer];

  // The placeholder's only view, smaller than the placeholder and without
  // constraints or a translated autoresizing mask.
  NSSplitView *split=[[[NSSplitView alloc] initWithFrame:NSMakeRect(0,60,380,340)] autorelease];
  [split setVertical:YES];
  [split setTranslatesAutoresizingMaskIntoConstraints:NO];
  [main addSubview:split];
  NSView *sidebar=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,120,340)] autorelease];
  NSView *detail=[[[NSView alloc] initWithFrame:NSMakeRect(121,0,259,340)] autorelease];
  [split addSubview:sidebar]; [split addSubview:detail];
  [sidebar addConstraint:[NSLayoutConstraint constraintWithItem:sidebar attribute:NSLayoutAttributeWidth
    relatedBy:NSLayoutRelationLessThanOrEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute multiplier:1 constant:180]];
  NSTextField *field=[[[NSTextField alloc] initWithFrame:NSMakeRect(10,306,100,24)] autorelease];
  [field setAutoresizingMask:NSViewWidthSizable|NSViewMinYMargin];
  [sidebar addSubview:field];

  // An island: a grid of items, the first of which AppKit widens with it.
  NSView *grid=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,259,340)] autorelease];
  [grid setAutoresizingMask:NSViewWidthSizable|NSViewHeightSizable];
  for (int i=0;i<120;i++) {
    Class itemClass=i==1 ? [IslandItem class] : [NSView class];
    NSView *item=[[[itemClass alloc] initWithFrame:NSMakeRect(0,i*2,259,2)] autorelease];
    if (i==0) [item setAutoresizingMask:NSViewWidthSizable];
    [grid addSubview:item];
  }
  // The second item is placed by constraints, as an arranged view of a
  // stack view.
  IslandItem *pinned=[[grid subviews] objectAtIndex:1];
  pinned->preferredWidth=100;
  [pinned setTranslatesAutoresizingMaskIntoConstraints:NO];
  [grid addConstraints:@[
    [NSLayoutConstraint constraintWithItem:pinned attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual
      toItem:grid attribute:NSLayoutAttributeLeading multiplier:1 constant:4],
    [NSLayoutConstraint constraintWithItem:grid attribute:NSLayoutAttributeTrailing relatedBy:NSLayoutRelationEqual
      toItem:pinned attribute:NSLayoutAttributeTrailing multiplier:1 constant:4],
    [NSLayoutConstraint constraintWithItem:pinned attribute:NSLayoutAttributeTop relatedBy:NSLayoutRelationEqual
      toItem:grid attribute:NSLayoutAttributeTop multiplier:1 constant:10],
    [NSLayoutConstraint constraintWithItem:pinned attribute:NSLayoutAttributeHeight relatedBy:NSLayoutRelationEqual
      toItem:nil attribute:NSLayoutAttributeNotAnAttribute multiplier:1 constant:2]]];
  [detail addSubview:grid];

  [window makeKeyAndOrderFront:nil]; pump(1);
  GTK4NativeWindowDecorationView *host=(id)[content superview];
  GTK4NativeControls *peers=host->_nativeControls;

  GtkWidget *nativeSplit=[peers widgetForView:split], *nativeMain=[peers widgetForView:main];
  CHECK(nativeSplit && nativeMain, @"the split views are native");
  graphene_rect_t bounds;
  CHECK(gtk_widget_compute_bounds(nativeSplit,nativeMain,&bounds), @"the inner split view has bounds");
  printf("inner split view %.0f,%.0f %.0fx%.0f in a %dx%d placeholder\n",bounds.origin.x,bounds.origin.y,
    bounds.size.width,bounds.size.height,gtk_widget_get_width(nativeMain),gtk_widget_get_height(nativeMain));
  CHECK(bounds.origin.x==0 && bounds.origin.y==0 && bounds.size.width==gtk_widget_get_width(nativeMain)
    && bounds.size.height==gtk_widget_get_height(nativeMain), @"a view with no layout of its own fills its placeholder");
  CHECK(NSEqualSizes([split frame].size,[main bounds].size), @"AppKit gets the size GTK gave it");

  CHECK(GTK4NativeIsCustomView([peers widgetForView:grid]), @"the grid is an island");
  NSView *first=[[grid subviews] objectAtIndex:0];
  CHECK(NSWidth([first frame])==NSWidth([grid frame]), @"the island's item starts as wide as the island");
  printf("grid %.0f wide, its constrained item %.0f wide\n",NSWidth([grid frame]),NSWidth([pinned frame]));
  CHECK(NSWidth([pinned frame])==NSWidth([grid frame])-8, @"the island's constrained item starts as wide as its constraints say");

  // Drag the divider past the sidebar's largest width.
  GtkWidget *paned=nativeSplit;
  CHECK(GTK_IS_PANED(paned), @"the inner split view is a GtkPaned");
  gtk_paned_set_position(GTK_PANED(paned),260); pump(2);
  printf("divider at %d, sidebar %.0f wide, grid %.0f wide, its item %.0f wide, its constrained item %.0f wide\n",
    gtk_paned_get_position(GTK_PANED(paned)),NSWidth([sidebar frame]),NSWidth([grid frame]),NSWidth([first frame]),NSWidth([pinned frame]));
  CHECK(gtk_paned_get_position(GTK_PANED(paned))==180, @"the divider stops at the sidebar's largest width");
  CHECK(NSWidth([sidebar frame])==180, @"AppKit's sidebar is as wide as GTK's");
  CHECK(NSWidth([first frame])==NSWidth([grid frame]), @"AppKit lays out what is inside an island");
  CHECK(NSWidth([pinned frame])==NSWidth([grid frame])-8, @"AppKit solves the constraints inside an island");

  // The island's allocation stays fixed while its internal constraints change.
  GtkWidget *nativeGrid=[peers widgetForView:grid];
  CGFloat gridWidth=NSWidth(grid.frame);
  NSLayoutConstraint *leading=[grid.constraints objectAtIndex:0];
  leading.constant=18;
  [window layoutIfNeeded]; pump(.3);
  CHECK(NSWidth(pinned.frame)==gridWidth-22, @"a changed inset lays out an island without resizing it");

  NSLayoutConstraint *width=[pinned.widthAnchor constraintGreaterThanOrEqualToConstant:80];
  [width setActive:YES]; pump(.3);
  int minimum, natural;
  gtk_widget_measure(nativeGrid,GTK_ORIENTATION_HORIZONTAL,-1,&minimum,&natural,NULL,NULL);
  printf("island minimum %d, natural %d, allocated %.0f\n",minimum,natural,gridWidth);
  CHECK(minimum==102 && natural==122, @"GTK measures the required width and the intrinsic width with both insets");
  pinned->preferredWidth=140;
  [pinned invalidateIntrinsicContentSize]; pump(.3);
  gtk_widget_measure(nativeGrid,GTK_ORIENTATION_HORIZONTAL,-1,&minimum,&natural,NULL,NULL);
  CHECK(minimum==102 && natural==162, @"an intrinsic size change updates the island's natural size");
  width.priority=750; pump(.3);
  gtk_widget_measure(nativeGrid,GTK_ORIENTATION_HORIZONTAL,-1,&minimum,&natural,NULL,NULL);
  CHECK(minimum==22 && natural==162, @"an optional width does not raise GTK's minimum");
  [width setActive:NO]; pump(.3);
  CHECK([peers widgetForView:grid]==nativeGrid && NSWidth(grid.frame)==gridWidth,
    @"changing island constraints keeps the widget and allocation");
  NSUInteger before=pinned->layouts;
  [pinned setNeedsLayout:YES]; pump(.3);
  CHECK(pinned->layouts==before+1, @"a dirty descendant gets one layout pass");
  pump(.3);
  CHECK(pinned->layouts==before+1, @"an idle island stays clean");

  // Glyphs' sidebar: a filter panel that hugs its search field, an outline
  // below it that takes the rest of the pane, and a bar at the bottom. The
  // panel's container is as tall as the field's constraints make it, even
  // with two of them contradicting each other (one is left out, as in
  // AppKit).
  NSWindow *sideWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(100,100,300,600)
    styleMask:NSTitledWindowMask|NSResizableWindowMask backing:NSBackingStoreBuffered defer:NO];
  NSView *pane=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,300,600)] autorelease];
  [pane setTranslatesAutoresizingMaskIntoConstraints:NO];
  [[sideWindow contentView] addSubview:pane];
  NSVisualEffectView *panel=[[[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0,520,300,80)] autorelease];
  NSSearchField *search=[[[NSSearchField alloc] initWithFrame:NSMakeRect(9,527,282,24)] autorelease];
  NSScrollView *outline=[[[NSScrollView alloc] initWithFrame:NSMakeRect(0,33,300,487)] autorelease];
  [outline setHasVerticalScroller:YES];
  [outline setDocumentView:[[[NSView alloc] initWithFrame:NSMakeRect(0,0,280,90)] autorelease]];
  NSView *bar=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,300,33)] autorelease];
  NSButton *add=[[[NSButton alloc] initWithFrame:NSMakeRect(6,5,20,19)] autorelease];
  [add setTitle:@"+"];
  for (NSView *view in @[panel,search,outline,bar,add]) [view setTranslatesAutoresizingMaskIntoConstraints:NO];
  [panel addSubview:search]; [bar addSubview:add];
  [pane addSubview:panel]; [pane addSubview:outline]; [pane addSubview:bar];
  NSView *sideContent=[sideWindow contentView];
  [NSLayoutConstraint activateConstraints:@[
    [pane.leadingAnchor constraintEqualToAnchor:sideContent.leadingAnchor],
    [pane.trailingAnchor constraintEqualToAnchor:sideContent.trailingAnchor],
    [pane.topAnchor constraintEqualToAnchor:sideContent.topAnchor],
    [pane.bottomAnchor constraintEqualToAnchor:sideContent.bottomAnchor],
    [panel.topAnchor constraintEqualToAnchor:pane.topAnchor],
    [panel.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor],
    [panel.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor],
    [outline.topAnchor constraintEqualToAnchor:panel.bottomAnchor],
    [outline.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor],
    [outline.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor],
    [bar.topAnchor constraintEqualToAnchor:outline.bottomAnchor],
    [bar.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor],
    [bar.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor],
    [bar.bottomAnchor constraintEqualToAnchor:pane.bottomAnchor],
    [search.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:9],
    [panel.trailingAnchor constraintEqualToAnchor:search.trailingAnchor constant:9],
    [search.topAnchor constraintEqualToAnchor:panel.topAnchor constant:8],
    [panel.bottomAnchor constraintEqualToAnchor:search.bottomAnchor constant:6],
    [search.topAnchor constraintEqualToAnchor:panel.topAnchor constant:51],
    [add.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:6],
    [add.topAnchor constraintEqualToAnchor:bar.topAnchor constant:5],
    [bar.bottomAnchor constraintEqualToAnchor:add.bottomAnchor constant:5],
    [add.heightAnchor constraintEqualToConstant:19]]];
  [sideWindow makeKeyAndOrderFront:nil]; pump(1);
  GTK4NativeControls *sidePeers=((GTK4NativeWindowDecorationView *)[sideContent superview])->_nativeControls;
  GtkWidget *nativePane=[sidePeers widgetForView:pane];
  graphene_rect_t panelBounds, searchBounds, outlineBounds;
  CHECK(nativePane && gtk_widget_compute_bounds([sidePeers widgetForView:panel],nativePane,&panelBounds)
    && gtk_widget_compute_bounds([sidePeers widgetForView:search],nativePane,&searchBounds)
    && gtk_widget_compute_bounds([sidePeers widgetForView:outline],nativePane,&outlineBounds), @"the sidebar is native");
  printf("sidebar %d tall: panel %.0f tall with the search field at %.0f, outline %.0f tall\n",gtk_widget_get_height(nativePane),
    panelBounds.size.height,searchBounds.origin.y,outlineBounds.size.height);
  CHECK(panelBounds.size.height<searchBounds.size.height+60, @"the filter panel hugs its search field");
  CHECK(searchBounds.origin.y-panelBounds.origin.y<=52, @"the search field is at the top of its panel");
  CHECK(outlineBounds.size.height>gtk_widget_get_height(nativePane)-150, @"the outline takes the rest of the sidebar");
  [sideWindow close];

  printf("layout tests passed\n");
  [pool release];
  return 0;
}
