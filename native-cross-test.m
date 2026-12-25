#import <AppKit/AppKit.h>
#import "GTK4NativeWindow.h"
#import "GTK4NativeControls.h"
#import "GTK4NativeView.h"

/* Constraints between views in different containers, as AppKit allows: the
   fields of a stack view's rows line up in one column, each row with its own
   label. The constraints are activated from code, as an application's
   -awakeFromNib does, so they belong to the stack view, the rows' nearest
   common ancestor. The stack view and its rows stay native. */

#define CHECK(value, message) NSCAssert((value), (message))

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
static void activate(id item, NSLayoutAttribute attribute, NSLayoutRelation relation, id other, NSLayoutAttribute otherAttribute, CGFloat constant)
{
  [[NSLayoutConstraint constraintWithItem:item attribute:attribute relatedBy:relation
    toItem:other attribute:otherAttribute multiplier:1 constant:constant] setActive:YES];
}
static graphene_rect_t bounds(GtkWidget *widget, GtkWidget *within)
{
  graphene_rect_t rect;
  CHECK(gtk_widget_compute_bounds(widget, within, &rect), @"native widget has bounds");
  return rect;
}
static NSTextField *label(NSString *text)
{
  NSTextField *label=[[[NSTextField alloc] initWithFrame:NSMakeRect(0,0,60,16)] autorelease];
  [label setStringValue:text]; [label setEditable:NO]; [label setBezeled:NO]; [label setDrawsBackground:NO];
  [label setTranslatesAutoresizingMaskIntoConstraints:NO];
  // As Interface Builder makes labels: they hug their text, the fields grow.
  [label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  return label;
}
// A row: a label, then a field to the row's end.
static NSView *row(NSTextField *caption, NSTextField *field)
{
  NSView *row=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,320,26)] autorelease];
  [row setTranslatesAutoresizingMaskIntoConstraints:NO];
  [field setTranslatesAutoresizingMaskIntoConstraints:NO];
  [row addSubview:caption]; [row addSubview:field];
  activate(caption,NSLayoutAttributeLeading,NSLayoutRelationEqual,row,NSLayoutAttributeLeading,4);
  activate(field,NSLayoutAttributeLeading,NSLayoutRelationEqual,caption,NSLayoutAttributeTrailing,8);
  activate(field,NSLayoutAttributeTrailing,NSLayoutRelationEqual,row,NSLayoutAttributeTrailing,-4);
  activate(field,NSLayoutAttributeTop,NSLayoutRelationEqual,row,NSLayoutAttributeTop,2);
  activate(field,NSLayoutAttributeBottom,NSLayoutRelationEqual,row,NSLayoutAttributeBottom,-2);
  activate(caption,NSLayoutAttributeCenterY,NSLayoutRelationEqual,field,NSLayoutAttributeCenterY,0);
  return row;
}

int main(int argc, char **argv, char **env)
{
  [NSProcessInfo initializeWithArguments:argv count:argc environment:env];
  NSAutoreleasePool *pool=[NSAutoreleasePool new];
  [NSApplication sharedApplication]; [NSApp finishLaunching];
  NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(40,40,360,160)
    styleMask:NSTitledWindowMask|NSClosableWindowMask|NSResizableWindowMask backing:NSBackingStoreBuffered defer:NO];
  [window setReleasedWhenClosed:NO]; [window setTitle:@"Constraints across containers"];
  NSView *content=[window contentView];

  NSTextField *production=[[[NSTextField alloc] initWithFrame:NSMakeRect(0,0,120,22)] autorelease];
  [production setStringValue:@"(default)"];
  NSComboBox *script=[[[NSComboBox alloc] initWithFrame:NSMakeRect(0,0,120,24)] autorelease];
  NSComboBox *category=[[[NSComboBox alloc] initWithFrame:NSMakeRect(0,0,120,24)] autorelease];
  NSTextField *productionLabel=label(@"Production"), *scriptLabel=label(@"Script"), *categoryLabel=label(@"Category of the glyph");
  NSView *rows[3]={row(productionLabel,production),row(scriptLabel,script),row(categoryLabel,category)};

  NSStackView *stack=[NSStackView stackViewWithViews:@[rows[0],rows[1],rows[2]]];
  [stack setOrientation:NSUserInterfaceLayoutOrientationVertical];
  [stack setAlignment:NSLayoutAttributeLeading]; [stack setSpacing:2]; [stack setDetachesHiddenViews:YES];
  [stack setFrame:NSMakeRect(0,0,360,100)];
  [stack setTranslatesAutoresizingMaskIntoConstraints:NO];
  [content addSubview:stack];
  activate(stack,NSLayoutAttributeLeading,NSLayoutRelationEqual,content,NSLayoutAttributeLeading,0);
  activate(stack,NSLayoutAttributeTrailing,NSLayoutRelationEqual,content,NSLayoutAttributeTrailing,0);
  activate(stack,NSLayoutAttributeTop,NSLayoutRelationEqual,content,NSLayoutAttributeTop,0);
  // As Glyphs' xib sets it: the stack view hugs its rows harder than they
  // hug their content, so they fill it across.
  [stack setHuggingPriority:1000 forOrientation:NSLayoutConstraintOrientationHorizontal];
  // The column: what Glyphs' font view controller does in -awakeFromNib.
  activate(production,NSLayoutAttributeLeading,NSLayoutRelationEqual,script,NSLayoutAttributeLeading,0);
  activate(production,NSLayoutAttributeLeading,NSLayoutRelationEqual,category,NSLayoutAttributeLeading,0);
  activate(category,NSLayoutAttributeLeading,NSLayoutRelationEqual,script,NSLayoutAttributeLeading,0);
  NSUInteger held=0;
  for (NSLayoutConstraint *c in [stack constraints])
    if (([c firstItem]==production || [c firstItem]==category) && [c firstAttribute]==NSLayoutAttributeLeading) held++;
  CHECK(held==3, @"the stack view, the rows' common ancestor, holds the column's constraints");

  CHECK([GTK4NativeView supportsView:stack], @"a stack view with constraints across its rows is native");
  [window makeKeyAndOrderFront:nil]; pump(.6);
  GTK4NativeWindowDecorationView *host=(id)[content superview];
  GTK4NativeControls *peers=host->_nativeControls;
  GtkWidget *nativeStack=[peers widgetForView:stack];
  CHECK(nativeStack && !GTK_IS_BOX(nativeStack), @"the stack view lays out its constraints, not as a GtkBox");
  CHECK(strcmp(G_OBJECT_TYPE_NAME(nativeStack),"GSAppKitWidget"), @"the stack view is no island");
  GtkWidget *fields[3]={[peers widgetForView:production],[peers widgetForView:script],[peers widgetForView:category]};
  GtkWidget *labels[3]={[peers widgetForView:productionLabel],[peers widgetForView:scriptLabel],[peers widgetForView:categoryLabel]};
  for (int i=0;i<3;i++) {
    CHECK(fields[i] && labels[i], @"the rows' views are native");
    CHECK(gtk_widget_get_parent(fields[i])==[peers widgetForView:rows[i]], @"each field stays in its row's widget");
  }

  double column=0;
  for (int pass=0;pass<2;pass++) {
    graphene_rect_t stackRect=bounds(nativeStack,nativeStack);
    graphene_rect_t f[3], l[3], r[3];
    for (int i=0;i<3;i++) {
      f[i]=bounds(fields[i],nativeStack); l[i]=bounds(labels[i],nativeStack); r[i]=bounds([peers widgetForView:rows[i]],nativeStack);
    }
    double unit=(l[0].origin.x-r[0].origin.x)/4;
    CHECK(unit>0.5, @"a label starts its row's spacing in");
    printf("pass %d: stack %.0f wide, fields at %.0f %.0f %.0f, labels end at %.0f %.0f %.0f\n",pass,stackRect.size.width,
      f[0].origin.x,f[1].origin.x,f[2].origin.x,l[0].origin.x+l[0].size.width,l[1].origin.x+l[1].size.width,l[2].origin.x+l[2].size.width);
    CHECK(fabs(f[0].origin.x-f[1].origin.x)<1 && fabs(f[0].origin.x-f[2].origin.x)<1, @"the fields of the three rows line up");
    if (pass==0) column=f[0].origin.x;
    else CHECK(fabs(f[0].origin.x-column)<1, @"a wider window widens the fields, not the labels");
    // Each row puts its field right after its label, so the labels end
    // together, as in AppKit: the shorter ones are stretched.
    for (int i=0;i<3;i++)
      CHECK(fabs(l[i].origin.x+l[i].size.width+8*unit-f[i].origin.x)<1.5, @"each label ends where its row's constraint says");
    for (int i=0;i<3;i++) {
      CHECK(fabs(r[i].size.width-stackRect.size.width)<1, @"the rows are as wide as the stack view");
      CHECK(fabs(f[i].origin.x+f[i].size.width-(r[i].origin.x+r[i].size.width-4*unit))<1.5, @"each field reaches its row's end");
      CHECK(r[i].origin.y>=(i?r[i-1].origin.y+r[i-1].size.height:0)-0.5, @"the stack view keeps its rows apart");
    }
    // The longest label decides the column.
    GtkRequisition longest;
    gtk_widget_get_preferred_size(labels[2],NULL,&longest);
    CHECK(fabs(f[2].origin.x-(l[2].origin.x+longest.width+8*unit))<1.5, @"the longest label's text puts the column");
    NSRect a=[production convertRect:[production bounds] toView:nil], b=[category convertRect:[category bounds] toView:nil];
    CHECK(fabs(NSMinX(a)-NSMinX(b))<1.5, @"AppKit's frames show the column too");
    if (pass==0) {
      [window setFrame:NSMakeRect(40,40,520,[window frame].size.height) display:YES]; pump(.6);
    }
  }

  // A hidden row leaves the stack view, which closes up; the column stays.
  for (int pass=0;pass<2;pass++) {
    [rows[1] setHidden:pass==0]; pump(.6);
    GtkWidget *stackWidget=[peers widgetForView:stack];
    CHECK(stackWidget && !GTK_IS_BOX(stackWidget), @"the stack view stays a constraint container");
    graphene_rect_t r[3], f[3];
    for (int i=0;i<3;i++) if (i!=1 || pass==1) {
      r[i]=bounds([peers widgetForView:rows[i]],stackWidget); f[i]=bounds([peers widgetForView:i==0?production:i==1?script:category],stackWidget);
    }
    double unit=(bounds([peers widgetForView:productionLabel],stackWidget).origin.x-r[0].origin.x)/4;
    int above=pass==0?0:1;
    printf("%s row: next row at %.0f, the one above ends at %.0f\n",pass==0?"hidden":"shown again",r[2].origin.y,r[above].origin.y+r[above].size.height);
    if (pass==0) CHECK(!gtk_widget_get_visible([peers widgetForView:rows[1]]), @"the hidden row is hidden natively");
    CHECK(fabs(r[2].origin.y-(r[above].origin.y+r[above].size.height+2*unit))<1.5,
      pass==0?@"the stack view closes up over a hidden row":@"a row shown again takes its place");
    CHECK(fabs(f[0].origin.x-f[2].origin.x)<1, @"the column stays");
  }

  [window close]; [window release];
  printf("constraints across containers test passed\n");
  [pool release];
  return 0;
}
