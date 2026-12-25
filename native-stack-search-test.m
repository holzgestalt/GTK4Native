#import <AppKit/AppKit.h>
#import "GTK4NativeWindow.h"
#import "GTK4NativeControls.h"
#import "GTK4NativeView.h"

/* Stack views become GtkBoxes and search fields GtkSearchEntries. The stack
   views are set up as a xib sets them up: in Auto Layout, constrained to a
   plain container, as the rows of a source list are. */

#define CHECK(value, message) NSCAssert((value), (message))

@interface SearchActions : NSObject
{
@public
  NSInteger actions, starts, ends;
  NSString *lastValue;
}
@end
@implementation SearchActions
- (void)search:(NSSearchField *)sender { actions++; ASSIGN(lastValue, [sender stringValue]); }
- (void)searchFieldDidStartSearching:(NSSearchField *)sender { starts++; }
- (void)searchFieldDidEndSearching:(NSSearchField *)sender { ends++; }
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
static void pin(NSView *view, NSView *container)
{
  [view setTranslatesAutoresizingMaskIntoConstraints:NO];
  [container addConstraint:[NSLayoutConstraint constraintWithItem:view attribute:NSLayoutAttributeLeading
    relatedBy:NSLayoutRelationEqual toItem:container attribute:NSLayoutAttributeLeading multiplier:1 constant:0]];
  [container addConstraint:[NSLayoutConstraint constraintWithItem:view attribute:NSLayoutAttributeTrailing
    relatedBy:NSLayoutRelationEqual toItem:container attribute:NSLayoutAttributeTrailing multiplier:1 constant:0]];
  [container addConstraint:[NSLayoutConstraint constraintWithItem:view attribute:NSLayoutAttributeCenterY
    relatedBy:NSLayoutRelationEqual toItem:container attribute:NSLayoutAttributeCenterY multiplier:1 constant:0]];
}
static void size(NSView *view, CGFloat width, CGFloat height)
{
  [view setTranslatesAutoresizingMaskIntoConstraints:NO];
  [view addConstraint:[NSLayoutConstraint constraintWithItem:view attribute:NSLayoutAttributeWidth
    relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute multiplier:1 constant:width]];
  [view addConstraint:[NSLayoutConstraint constraintWithItem:view attribute:NSLayoutAttributeHeight
    relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute multiplier:1 constant:height]];
}
static graphene_rect_t bounds(GtkWidget *widget, GtkWidget *within)
{
  graphene_rect_t rect;
  CHECK(gtk_widget_compute_bounds(widget, within, &rect), @"native widget has bounds");
  return rect;
}

int main(int argc, char **argv, char **env)
{
  [NSProcessInfo initializeWithArguments:argv count:argc environment:env];
  NSAutoreleasePool *pool=[NSAutoreleasePool new];
  [NSApplication sharedApplication]; [NSApp finishLaunching];
  NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(40,40,520,260)
    styleMask:NSTitledWindowMask|NSClosableWindowMask|NSResizableWindowMask backing:NSBackingStoreBuffered defer:NO];
  [window setReleasedWhenClosed:NO]; [window setTitle:@"Native Stack Views & Search Fields"];
  NSView *content=[window contentView];

  // A source list row: icon, name and badge, the name taking the room left.
  NSView *row=[[[NSView alloc] initWithFrame:NSMakeRect(20,200,300,24)] autorelease];
  [content addSubview:row];
  NSImageView *icon=[[[NSImageView alloc] initWithFrame:NSMakeRect(0,0,20,20)] autorelease];
  [icon setImage:[NSImage imageNamed:@"NSFolder"]]; size(icon,20,20);
  NSTextField *name=[[[NSTextField alloc] initWithFrame:NSMakeRect(0,0,100,16)] autorelease];
  [name setStringValue:@"Letters"]; [name setEditable:NO]; [name setBezeled:NO]; [name setDrawsBackground:NO];
  [name setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSButton *badge=[[[NSButton alloc] initWithFrame:NSMakeRect(0,0,40,22)] autorelease];
  [badge setTitle:@"12"];
  NSStackView *stack=[NSStackView stackViewWithViews:@[icon,name,badge]];
  [stack setFrame:NSMakeRect(0,0,300,24)];
  [stack setSpacing:4]; [stack setAlignment:NSLayoutAttributeCenterY];
  [stack setDistribution:NSStackViewDistributionFill]; [stack setDetachesHiddenViews:YES];
  [stack setCustomSpacing:10 afterView:icon];
  [row addSubview:stack]; pin(stack,row);

  // A bar whose slider sits in a stack view.
  NSView *bar=[[[NSView alloc] initWithFrame:NSMakeRect(20,150,300,30)] autorelease];
  [content addSubview:bar];
  NSSlider *slider=[[[NSSlider alloc] initWithFrame:NSMakeRect(0,0,160,24)] autorelease];
  [slider setMinValue:0]; [slider setMaxValue:1]; [slider setDoubleValue:.5];
  NSButton *zoom=[[[NSButton alloc] initWithFrame:NSMakeRect(0,0,40,24)] autorelease];
  [zoom setTitle:@"Fit"];
  NSStackView *barStack=[NSStackView stackViewWithViews:@[slider,zoom]];
  [barStack setFrame:NSMakeRect(0,0,300,30)];
  [bar addSubview:barStack]; pin(barStack,bar);

  SearchActions *target=[SearchActions new];
  NSSearchField *search=[[[NSSearchField alloc] initWithFrame:NSMakeRect(20,90,240,24)] autorelease];
  [[search cell] setPlaceholderString:@"Search"];
  [[search cell] setSendsSearchStringImmediately:YES];
  [search setTarget:target]; [search setAction:@selector(search:)]; [search setDelegate:(id)target];
  [content addSubview:search];
  NSSearchField *optionsSearch=[[[NSSearchField alloc] initWithFrame:NSMakeRect(20,40,240,24)] autorelease];
  NSMenu *options=[[[NSMenu alloc] initWithTitle:@"Options"] autorelease];
  [options addItemWithTitle:@"Names" action:NULL keyEquivalent:@""];
  [[optionsSearch cell] setSearchMenuTemplate:options];
  [content addSubview:optionsSearch];

  CHECK([GTK4NativeView supportsView:stack], @"a plain stack view is native");
  CHECK([GTK4NativeView supportsView:row] && [GTK4NativeView supportsView:bar], @"a stack view keeps its container native");
  CHECK([GTK4NativeView supportsView:search], @"a search field is native");

  [window makeKeyAndOrderFront:nil]; pump(.5);
  GTK4NativeWindowDecorationView *host=(id)[content superview];
  GTK4NativeControls *peers=host->_nativeControls;

  // Stack view: one GtkBox holding its views in order.
  GtkWidget *box=[peers widgetForView:stack];
  GtkWidget *nativeIcon=[peers widgetForView:icon], *nativeName=[peers widgetForView:name], *nativeBadge=[peers widgetForView:badge];
  CHECK(GTK_IS_BOX(box), @"the stack view is a GtkBox");
  CHECK(gtk_orientable_get_orientation(GTK_ORIENTABLE(box))==GTK_ORIENTATION_HORIZONTAL, @"the box keeps the stack's orientation");
  CHECK(nativeIcon && nativeName && nativeBadge, @"the arranged views are native");
  // A view with a required size sits in a slot that holds it at that size.
  GtkWidget *iconItem=gtk_widget_get_parent(nativeIcon);
  CHECK(iconItem!=box && gtk_widget_get_parent(iconItem)==box, @"the icon's required size gives it a slot in the box");
  CHECK(gtk_widget_get_parent(nativeName)==box && gtk_widget_get_parent(nativeBadge)==box,
    @"the other arranged views are the box's children");
  CHECK(gtk_widget_get_first_child(box)==iconItem && gtk_widget_get_next_sibling(iconItem)==nativeName
    && gtk_widget_get_next_sibling(nativeName)==nativeBadge, @"the box keeps the arranged order");
  CHECK(GTK_IS_LABEL(nativeName), @"the name is a native label");
  CHECK(gtk_widget_get_hexpand(nativeName) && !gtk_widget_get_hexpand(iconItem) && !gtk_widget_get_hexpand(nativeBadge),
    @"the view that hugs least takes the room left");
  CHECK(gtk_widget_get_valign(iconItem)==GTK_ALIGN_CENTER && gtk_widget_get_valign(nativeBadge)==GTK_ALIGN_CENTER,
    @"centerY alignment centers the views");

  int spacing=gtk_box_get_spacing(GTK_BOX(box));
  CHECK(spacing>0, @"the box keeps the stack's spacing");
  double unit=spacing/4.0;
  graphene_rect_t iconRect=bounds(nativeIcon,box), nameRect=bounds(nativeName,box), badgeRect=bounds(nativeBadge,box), boxRect=bounds(box,box);
  CHECK(fabs(iconRect.size.width-20*unit)<1.5 && fabs(iconRect.size.height-20*unit)<1.5, @"the icon keeps its required size");
  CHECK(fabs(nameRect.origin.x-(iconRect.origin.x+iconRect.size.width)-10*unit)<1.5, @"a custom spacing follows the icon");
  CHECK(fabs(badgeRect.origin.x-(nameRect.origin.x+nameRect.size.width)-4*unit)<1.5, @"the stack's spacing separates the others");
  CHECK(fabs(badgeRect.origin.x+badgeRect.size.width-boxRect.size.width)<1.5, @"a fill distribution fills the stack");
  CHECK(fabs(boxRect.size.width-300*unit)<2, @"the row's constraints give the box its width");

  // A hidden arranged view leaves the stack; the name takes its room.
  float nameWidth=nameRect.size.width;
  [badge setHidden:YES]; pump(.3);
  CHECK([peers widgetForView:stack]==box, @"hiding a view keeps the box");
  CHECK(!gtk_widget_get_visible(nativeBadge), @"the hidden view is hidden natively");
  nameRect=bounds(nativeName,box);
  CHECK(nameRect.size.width>nameWidth+30*unit, @"a detached hidden view gives its room to the others");
  [badge setHidden:NO]; pump(.3);

  // The slider in the bar's stack view is a native scale.
  CHECK(GTK_IS_BOX([peers widgetForView:barStack]), @"the bar's stack view is a GtkBox");
  CHECK(GTK_IS_SCALE([peers widgetForView:slider]), @"a slider in a stack view is native");

  // Search field: a GtkSearchEntry that searches as the text changes.
  GtkWidget *entry=[peers widgetForView:search];
  CHECK(GTK_IS_SEARCH_ENTRY(entry), @"a search field is a GtkSearchEntry");
#if GTK_CHECK_VERSION(4,10,0)
  CHECK(!g_strcmp0(gtk_search_entry_get_placeholder_text(GTK_SEARCH_ENTRY(entry)),"Search"), @"the search entry shows the placeholder");
#endif
  gtk_editable_set_text(GTK_EDITABLE(entry),"ab"); pump(.2);
  CHECK([[search stringValue] isEqual:@"ab"], @"typing sets the search string");
  CHECK(target->actions==1 && [target->lastValue isEqual:@"ab"], @"typing searches");
  CHECK(target->starts==1 && target->ends==0, @"the delegate hears that a search started");
  gtk_editable_set_text(GTK_EDITABLE(entry),"abc"); pump(.2);
  CHECK(target->actions==2 && target->starts==1, @"refining a search searches again without starting anew");
  g_signal_emit_by_name(entry,"activate"); pump(.2);
  CHECK(target->actions==3 && [target->lastValue isEqual:@"abc"], @"Return sends the whole search string");
  g_signal_emit_by_name(entry,"stop-search"); pump(.2);
  CHECK([[search stringValue] isEqual:@""] && target->ends==1, @"Escape clears the search and ends it");
  NSInteger actionsBefore=target->actions;
  [search setStringValue:@"from code"]; pump(.3);
  CHECK(!strcmp(gtk_editable_get_text(GTK_EDITABLE([peers widgetForView:search])),"from code"), @"the entry follows the field");
  CHECK(target->actions==actionsBefore, @"a text the application sets is no search");

  // A search menu needs an icon to open it.
  GtkWidget *optionsEntry=[peers widgetForView:optionsSearch];
  CHECK(GTK_IS_ENTRY(optionsEntry), @"a search field with a menu is an entry with icons");
  CHECK(!g_strcmp0(gtk_entry_get_icon_name(GTK_ENTRY(optionsEntry),GTK_ENTRY_ICON_PRIMARY),"system-search-symbolic")
    && !g_strcmp0(gtk_entry_get_icon_name(GTK_ENTRY(optionsEntry),GTK_ENTRY_ICON_SECONDARY),"edit-clear-symbolic"),
    @"the entry has search and clear icons");

  // Stack views from a xib, as a sidebar's form: aligned to the leading edge,
  // with rows filling it where it hugs them harder than they hug their
  // content (as Glyphs' info panel), and at their size with Interface
  // Builder's default.
  NSStackView *forms[2];
  for (int i=0;i<2;i++) {
    NSString *xib=[NSString stringWithFormat:@"<?xml version='1.0' encoding='utf-8'?>"
      "<document type=\"com.apple.InterfaceBuilder3.Cocoa.XIB\" version=\"3.0\" toolsVersion=\"24765\" targetRuntime=\"MacOSX.Cocoa\" propertyAccessControl=\"none\" useAutolayout=\"YES\">"
      "<dependencies><plugIn identifier=\"com.apple.InterfaceBuilder.CocoaPlugin\" version=\"24765\"/></dependencies><objects>"
      "<customObject id=\"-2\" userLabel=\"File's Owner\" customClass=\"NSObject\"/>"
      "<customObject id=\"-1\" userLabel=\"First Responder\" customClass=\"FirstResponder\"/>"
      "<customObject id=\"-3\" userLabel=\"Application\" customClass=\"NSObject\"/>"
      "<stackView distribution=\"fill\" orientation=\"vertical\" alignment=\"leading\" spacing=\"2\" horizontalStackHuggingPriority=\"%@\" verticalStackHuggingPriority=\"%@\" detachesHiddenViews=\"YES\" translatesAutoresizingMaskIntoConstraints=\"NO\" id=\"S1\">"
      "<rect key=\"frame\" x=\"0.0\" y=\"0.0\" width=\"110\" height=\"42\"/><subviews>"
      "<customView translatesAutoresizingMaskIntoConstraints=\"NO\" id=\"A1\"><rect key=\"frame\" x=\"0.0\" y=\"22\" width=\"60\" height=\"20\"/></customView>"
      "<customView translatesAutoresizingMaskIntoConstraints=\"NO\" id=\"B1\"><rect key=\"frame\" x=\"0.0\" y=\"0.0\" width=\"60\" height=\"20\"/></customView>"
      "</subviews><visibilityPriorities><integer value=\"1000\"/><integer value=\"1000\"/></visibilityPriorities>"
      "<customSpacing><real value=\"3.4028234663852886e+38\"/><real value=\"3.4028234663852886e+38\"/></customSpacing>"
      "</stackView></objects></document>", i==0?@"1000":@"249.99998474121094", i==0?@"1000":@"249.99998474121094"];
    NSNib *nib=[[[NSNib alloc] initWithNibData:[xib dataUsingEncoding:NSUTF8StringEncoding] bundle:nil] autorelease];
    NSArray *objects=nil;
    CHECK([nib instantiateWithOwner:NSApp topLevelObjects:&objects], @"the form's xib loads");
    forms[i]=nil;
    for (id object in objects) if ([object isKindOfClass:[NSStackView class]]) forms[i]=object;
    CHECK(forms[i] && [forms[i] alignment]==NSLayoutAttributeLeading, @"a xib's stack view keeps its alignment");
    CHECK([forms[i] huggingPriorityForOrientation:NSLayoutConstraintOrientationHorizontal]==(i==0?1000:(float)249.99998474121094),
      @"a xib's stack view keeps its hugging priority");
    [content addSubview:forms[i]];
    [[forms[i].leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:280+120*i] setActive:YES];
    [[forms[i].widthAnchor constraintEqualToConstant:110] setActive:YES];
    [[forms[i].topAnchor constraintEqualToAnchor:content.topAnchor constant:10] setActive:YES];
    for (NSView *row in forms[i].arrangedSubviews) {
      NSTextField *value=[[[NSTextField alloc] initWithFrame:NSMakeRect(0,0,40,16)] autorelease];
      [value setStringValue:@"12"]; [value setEditable:NO]; [value setBezeled:NO]; [value setDrawsBackground:NO];
      [value setTranslatesAutoresizingMaskIntoConstraints:NO];
      [row addSubview:value];
      [[value.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:2] setActive:YES];
      [[value.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-2] setActive:YES];
      [[value.topAnchor constraintEqualToAnchor:row.topAnchor] setActive:YES];
      [[value.bottomAnchor constraintEqualToAnchor:row.bottomAnchor] setActive:YES];
    }
  }
  setvbuf(stdout,NULL,_IONBF,0);
  pump(.6);
  peers=((GTK4NativeWindowDecorationView *)[content superview])->_nativeControls;
  for (int i=0;i<2;i++) {
    GtkWidget *formBox=[peers widgetForView:forms[i]];
    CHECK(GTK_IS_BOX(formBox), @"a xib's stack view is a GtkBox");
    graphene_rect_t boxBounds=bounds(formBox,formBox);
    for (NSView *row in forms[i].arrangedSubviews) {
      graphene_rect_t rowBounds=bounds([peers widgetForView:row],formBox);
      printf("form %d: row %.0f wide at %.0f in a %.0f wide box\n",i,rowBounds.size.width,rowBounds.origin.x,boxBounds.size.width);
      CHECK(fabs(rowBounds.origin.x)<1, @"leading alignment puts the rows at the leading edge");
      if (i==0) CHECK(fabs(rowBounds.size.width-boxBounds.size.width)<1, @"rows fill a stack view that hugs them harder");
      else CHECK(rowBounds.size.width<boxBounds.size.width-20, @"rows keep their size with the default hugging");
    }
    // The rows' own constraints size them, not their frames in the xib: the
    // stack view, and a sidebar holding it, can get narrower than they were.
    int formMinimum=0;
    gtk_widget_measure(formBox,GTK_ORIENTATION_HORIZONTAL,-1,&formMinimum,NULL,NULL,NULL);
    printf("form %d: minimum width %d\n",i,formMinimum);
    CHECK(formMinimum<50, @"a stack view's rows sized by constraints have no minimum from their frames");
  }

  [window close]; [window release]; [target release];
  printf("native stack view and search field tests passed\n");
  [pool release];
  return 0;
}
