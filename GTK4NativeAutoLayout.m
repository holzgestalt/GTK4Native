#import <Foundation/Foundation.h>
#import <math.h>
#import "GTK4NativeAutoLayout.h"

/* libs-gui's Cassowary solver. Its headers are private, so the classes are
 * looked up at runtime and only the methods used here are declared. */
@protocol GTK4CSVariable <NSObject>
+ (id)variableWithValue:(CGFloat)value name:(NSString *)name;
- (CGFloat)value;
@end
@protocol GTK4CSExpression <NSObject>
- (id)initWithConstant:(CGFloat)constant;
- (void)addVariable:(id)variable coefficient:(CGFloat)coefficient;
- (void)multiplyConstantAndTermsBy:(CGFloat)value;
- (NSArray *)termVariables;
@end
@protocol GTK4CSStrength <NSObject>
- (id)initWithName:(NSString *)name strength:(double)strength;
@end
@protocol GTK4CSConstraint <NSObject>
- (id)initLinearConstraintWithExpression:(id)expression strength:(id)strength variable:(id)variable;
- (id)initLinearInequityConstraintWithExpression:(id)expression;
- (id)initEditConstraintWithVariable:(id)variable strength:(id)strength;
- (void)setStrength:(id)strength;
@end
@protocol GTK4CSSolver <NSObject>
- (void)enablePriorityLevels;
- (void)beginUpdates;
- (void)endUpdates;
- (void)addConstraint:(id)constraint;
- (void)suggestEditVariable:(id)variable equals:(CGFloat)value;
@end

static Class VariableClass, ExpressionClass, StrengthClass, ConstraintClass, SolverClass;

static gboolean solverAvailable(void)
{
  static int available=-1;
  if(available<0) {
    VariableClass=NSClassFromString(@"GSCSVariable");
    ExpressionClass=NSClassFromString(@"GSCSLinearExpression");
    StrengthClass=NSClassFromString(@"GSCSStrength");
    ConstraintClass=NSClassFromString(@"GSCSConstraint");
    SolverClass=NSClassFromString(@"GSCassowarySolver");
    available=VariableClass && ExpressionClass && StrengthClass && ConstraintClass && SolverClass
      && [SolverClass instancesRespondToSelector:@selector(enablePriorityLevels)]
      && [SolverClass instancesRespondToSelector:@selector(beginUpdates)]
      && [SolverClass instancesRespondToSelector:@selector(suggestEditVariable:equals:)]
      && [ConstraintClass instancesRespondToSelector:@selector(initEditConstraintWithVariable:strength:)];
    if(!available)
      g_warning("GTK4Native: libs-gui's constraint solver is unavailable; using GtkConstraintLayout");
  }
  return available;
}

/* AppKit priorities, compared level by level. */
static const double RequiredPriority=1000;
// Above every AppKit priority below required: the container size that GTK
// asks for, or that it allocates.
static const double ContainerPriority=999.5;
// Children prefer their natural size, as with GtkConstraintLayout's MEDIUM
// stays (the theme maps AppKit priorities to GTK strengths times 1000).
static const double NaturalPriority=1;
// Natural measurement: the nib size of the view, unless children or AppKit
// constraints need otherwise; without one, the smallest container that
// satisfies everything else.
static const double NibSizePriority=1.5;
static const double ShrinkPriority=0.0001;

static double priorityForStrength(int strength)
{
  if(strength>=GTK_CONSTRAINT_STRENGTH_REQUIRED) return RequiredPriority;
  if(strength>=GTK_CONSTRAINT_STRENGTH_STRONG) return 999;
  return MIN(999,MAX(ShrinkPriority*10,strength/1000.0));
}

/* One solve. Variables exist for the container size, and for the frame of
 * each child and guide. The container's own origin is (0,0). */
typedef struct {
  gpointer key;
  id<GTK4CSVariable> left, top, width, height;
} Item;

typedef struct {
  GHashTable *items;     // key -> Item*, NULL key for the container
  Item container;
  GArray *storage;
  id<GTK4CSSolver> solver;
  gboolean rtl;
} Solve;

typedef struct {
  GtkLayoutManager parent;
  GPtrArray *constraints;
  GPtrArray *guides;
  /* The allocation's solver, kept while its input is the same: a new
     allocation only suggests the container's size to it (edit variables),
     instead of building every constraint again. */
  Solve allocation;
  GArray *allocationInput;
} GTK4NativeAutoLayout;
typedef struct { GtkLayoutManagerClass parent; } GTK4NativeAutoLayoutClass;
G_DEFINE_TYPE(GTK4NativeAutoLayout, gtk4_native_auto_layout, GTK_TYPE_LAYOUT_MANAGER)

static id strengthObject(double priority)
{ return [[[StrengthClass alloc] initWithName:nil strength:priority] autorelease]; }

static id<GTK4CSVariable> newVariable(void)
{ return [VariableClass variableWithValue:0 name:nil]; }

static Item *itemFor(Solve *solve,gpointer key,gboolean *known)
{
  if(!key) { *known=TRUE; return &solve->container; }
  Item *item=g_hash_table_lookup(solve->items,key);
  *known=item!=NULL;
  return item;
}

/* Adds coefficient * attribute of item to the expression. */
static void addAttribute(Solve *solve,id expression,Item *item,GtkConstraintAttribute attr,double coefficient)
{
  if(attr==GTK_CONSTRAINT_ATTRIBUTE_START) attr=solve->rtl?GTK_CONSTRAINT_ATTRIBUTE_RIGHT:GTK_CONSTRAINT_ATTRIBUTE_LEFT;
  if(attr==GTK_CONSTRAINT_ATTRIBUTE_END) attr=solve->rtl?GTK_CONSTRAINT_ATTRIBUTE_LEFT:GTK_CONSTRAINT_ATTRIBUTE_RIGHT;
  double origin=0,extent=0; BOOL horizontal=YES;
  switch(attr) {
    case GTK_CONSTRAINT_ATTRIBUTE_LEFT: origin=1; break;
    case GTK_CONSTRAINT_ATTRIBUTE_RIGHT: origin=1; extent=1; break;
    case GTK_CONSTRAINT_ATTRIBUTE_CENTER_X: origin=1; extent=0.5; break;
    case GTK_CONSTRAINT_ATTRIBUTE_WIDTH: extent=1; break;
    // The theme converts baselines to edges before it gets here.
    case GTK_CONSTRAINT_ATTRIBUTE_BASELINE:
    case GTK_CONSTRAINT_ATTRIBUTE_TOP: horizontal=NO; origin=1; break;
    case GTK_CONSTRAINT_ATTRIBUTE_BOTTOM: horizontal=NO; origin=1; extent=1; break;
    case GTK_CONSTRAINT_ATTRIBUTE_CENTER_Y: horizontal=NO; origin=1; extent=0.5; break;
    case GTK_CONSTRAINT_ATTRIBUTE_HEIGHT: horizontal=NO; extent=1; break;
    default: return;
  }
  id originVariable=horizontal?item->left:item->top;
  id extentVariable=horizontal?item->width:item->height;
  if(origin && originVariable) [expression addVariable:originVariable coefficient:origin*coefficient];
  if(extent && extentVariable) [expression addVariable:extentVariable coefficient:extent*coefficient];
}

/* expression REL 0 */
static void addExpression(Solve *solve,id expression,GtkConstraintRelation relation,double priority)
{
  if(![[expression termVariables] count]) return;
  id constraint;
  if(relation==GTK_CONSTRAINT_RELATION_EQ)
    constraint=[[ConstraintClass alloc] initLinearConstraintWithExpression:expression
      strength:strengthObject(priority) variable:nil];
  else {
    if(relation==GTK_CONSTRAINT_RELATION_LE) [expression multiplyConstantAndTermsBy:-1];
    constraint=[[ConstraintClass alloc] initLinearInequityConstraintWithExpression:expression];
    [constraint setStrength:strengthObject(priority)];
  }
  [solve->solver addConstraint:constraint];
  [constraint release];
}

static void addValue(Solve *solve,id variable,GtkConstraintRelation relation,double value,double priority)
{
  if(!variable) return;
  id expression=[[[ExpressionClass alloc] initWithConstant:-value] autorelease];
  [expression addVariable:variable coefficient:1];
  addExpression(solve,expression,relation,priority);
}

static void initItem(Item *item,gpointer key)
{
  item->key=key;
  item->left=newVariable(); item->top=newVariable();
  item->width=newVariable(); item->height=newVariable();
}

/* Builds and solves the layout. width/height < 0 leave a container size free,
 * otherwise they are suggested at the given priorities. With relax, required
 * AppKit constraints become strong preferences, so contradictory input still
 * lays out. */
static BOOL solveLayout(GTK4NativeAutoLayout *self,GtkWidget *widget,Solve *solve,
  double width,double widthPriority,double height,double heightPriority,BOOL relax)
{
  solve->items=g_hash_table_new(NULL,NULL);
  solve->storage=g_array_new(FALSE,TRUE,sizeof(Item));
  solve->rtl=gtk_widget_get_direction(widget)==GTK_TEXT_DIR_RTL;
  solve->container=(Item){NULL,nil,nil,newVariable(),newVariable()};
  solve->solver=[[[SolverClass alloc] init] autorelease];
  [solve->solver enablePriorityLevels];

  int count=0;
  for(GtkWidget *child=gtk_widget_get_first_child(widget);child;child=gtk_widget_get_next_sibling(child)) count++;
  g_array_set_size(solve->storage,count+self->guides->len);
  int index=0;
  for(GtkWidget *child=gtk_widget_get_first_child(widget);child;child=gtk_widget_get_next_sibling(child)) {
    Item *item=&g_array_index(solve->storage,Item,index++);
    initItem(item,child);
    g_hash_table_insert(solve->items,child,item);
  }
  for(guint i=0;i<self->guides->len;i++) {
    Item *item=&g_array_index(solve->storage,Item,index++);
    initItem(item,g_ptr_array_index(self->guides,i));
    g_hash_table_insert(solve->items,item->key,item);
  }

  @try {
    [solve->solver beginUpdates];
    addValue(solve,solve->container.width,GTK_CONSTRAINT_RELATION_GE,0,RequiredPriority);
    addValue(solve,solve->container.height,GTK_CONSTRAINT_RELATION_GE,0,RequiredPriority);
    for(GtkWidget *child=gtk_widget_get_first_child(widget);child;child=gtk_widget_get_next_sibling(child)) {
      if(!gtk_widget_should_layout(child)) continue;
      Item *item=g_hash_table_lookup(solve->items,child);
      GtkRequisition minimum,natural;
      gtk_widget_get_preferred_size(child,&minimum,&natural);
      addValue(solve,item->width,GTK_CONSTRAINT_RELATION_GE,minimum.width,RequiredPriority);
      addValue(solve,item->height,GTK_CONSTRAINT_RELATION_GE,minimum.height,RequiredPriority);
      addValue(solve,item->width,GTK_CONSTRAINT_RELATION_EQ,natural.width,NaturalPriority);
      addValue(solve,item->height,GTK_CONSTRAINT_RELATION_EQ,natural.height,NaturalPriority);
    }
    for(guint i=0;i<self->guides->len;i++) {
      GtkConstraintGuide *guide=g_ptr_array_index(self->guides,i);
      Item *item=g_hash_table_lookup(solve->items,guide);
      int minimumWidth=0,minimumHeight=0,naturalWidth=0,naturalHeight=0,maximumWidth=G_MAXINT,maximumHeight=G_MAXINT;
      gtk_constraint_guide_get_min_size(guide,&minimumWidth,&minimumHeight);
      gtk_constraint_guide_get_nat_size(guide,&naturalWidth,&naturalHeight);
      gtk_constraint_guide_get_max_size(guide,&maximumWidth,&maximumHeight);
      double priority=priorityForStrength(gtk_constraint_guide_get_strength(guide));
      addValue(solve,item->width,GTK_CONSTRAINT_RELATION_GE,minimumWidth,RequiredPriority);
      addValue(solve,item->height,GTK_CONSTRAINT_RELATION_GE,minimumHeight,RequiredPriority);
      if(maximumWidth<G_MAXINT) addValue(solve,item->width,GTK_CONSTRAINT_RELATION_LE,maximumWidth,RequiredPriority);
      if(maximumHeight<G_MAXINT) addValue(solve,item->height,GTK_CONSTRAINT_RELATION_LE,maximumHeight,RequiredPriority);
      addValue(solve,item->width,GTK_CONSTRAINT_RELATION_EQ,naturalWidth,priority);
      addValue(solve,item->height,GTK_CONSTRAINT_RELATION_EQ,naturalHeight,priority);
    }
    for(guint i=0;i<self->constraints->len;i++) {
      GtkConstraint *constraint=g_ptr_array_index(self->constraints,i);
      gboolean knownTarget,knownSource=TRUE;
      // Targets are not referenced by GtkConstraint; only resolve pointers
      // that are still children or guides of this layout.
      Item *target=itemFor(solve,gtk_constraint_get_target(constraint),&knownTarget);
      GtkConstraintAttribute sourceAttr=gtk_constraint_get_source_attribute(constraint);
      Item *source=sourceAttr==GTK_CONSTRAINT_ATTRIBUTE_NONE?NULL
        :itemFor(solve,gtk_constraint_get_source(constraint),&knownSource);
      if(!knownTarget || !knownSource) continue;
      id expression=[[[ExpressionClass alloc] initWithConstant:-gtk_constraint_get_constant(constraint)] autorelease];
      addAttribute(solve,expression,target,gtk_constraint_get_target_attribute(constraint),1);
      if(source) addAttribute(solve,expression,source,sourceAttr,-gtk_constraint_get_multiplier(constraint));
      double priority=priorityForStrength(gtk_constraint_get_strength(constraint));
      if(relax && priority>=RequiredPriority) priority=999;
      addExpression(solve,expression,gtk_constraint_get_relation(constraint),priority);
    }
    if(width>=0) addValue(solve,solve->container.width,GTK_CONSTRAINT_RELATION_EQ,width,widthPriority);
    if(height>=0) addValue(solve,solve->container.height,GTK_CONSTRAINT_RELATION_EQ,height,heightPriority);
    [solve->solver endUpdates];
  } @catch(NSException *exception) {
    return NO;
  }
  return YES;
}

static void solveFree(Solve *solve)
{
  if(solve->items) g_hash_table_destroy(solve->items);
  if(solve->storage) g_array_free(solve->storage,TRUE);
  solve->items=NULL; solve->storage=NULL;
}

static BOOL solveWithFallback(GTK4NativeAutoLayout *self,GtkWidget *widget,Solve *solve,
  double width,double widthPriority,double height,double heightPriority)
{
  BOOL ok=solveLayout(self,widget,solve,width,widthPriority,height,heightPriority,NO);
  if(ok) return YES;
  solveFree(solve);
  static gboolean warned;
  if(!warned) {
    warned=TRUE;
    g_warning("GTK4Native: required layout constraints of %s contradict each other; treating them as strong",
      G_OBJECT_TYPE_NAME(widget));
  }
  return solveLayout(self,widget,solve,width,widthPriority,height,heightPriority,YES);
}

static void autoLayoutMeasure(GtkLayoutManager *manager,GtkWidget *widget,GtkOrientation orientation,int forSize,
  int *minimum,int *natural,int *minimumBaseline,int *naturalBaseline)
{
  GTK4NativeAutoLayout *self=(GTK4NativeAutoLayout *)manager;
  BOOL horizontal=orientation==GTK_ORIENTATION_HORIZONTAL;
  double results[2]={0,0};
  @autoreleasepool {
    int nibSize=GPOINTER_TO_INT(g_object_get_data(G_OBJECT(widget),horizontal?"appkit-natural-width":"appkit-natural-height"));
    for(int pass=0;pass<2;pass++) {
      // Pass 0 shrinks the container above every soft constraint; pass 1
      // asks for the natural size below them.
      double priority=pass==0?ContainerPriority:nibSize>0?NibSizePriority:ShrinkPriority;
      double size=pass==1?nibSize:0;
      double opposite=forSize>0?forSize:-1;
      Solve solve={0};
      if(solveWithFallback(self,widget,&solve,horizontal?size:opposite,horizontal?priority:ContainerPriority,
          horizontal?opposite:size,horizontal?ContainerPriority:priority))
        results[pass]=[(horizontal?solve.container.width:solve.container.height) value];
      solveFree(&solve);
    }
  }
  int minimumValue=MAX(0,(int)ceil(results[0]-0.001));
  if(minimum) *minimum=minimumValue;
  if(natural) *natural=MAX(minimumValue,(int)ceil(results[1]-0.001));
  if(minimumBaseline) *minimumBaseline=-1;
  if(naturalBaseline) *naturalBaseline=-1;
}

/* Everything a solve depends on besides the container's size: the children
 * and their sizes, the guides and their sizes, and the direction. GtkConstraint
 * objects cannot change, and adding one drops the kept solver. */
static GArray *allocationInput(GTK4NativeAutoLayout *self,GtkWidget *widget)
{
  GArray *input=g_array_new(FALSE,FALSE,sizeof(gint64));
  gint64 value=gtk_widget_get_direction(widget)==GTK_TEXT_DIR_RTL; g_array_append_val(input,value);
  for(GtkWidget *child=gtk_widget_get_first_child(widget);child;child=gtk_widget_get_next_sibling(child)) {
    gint64 values[6]={(gint64)(gintptr)child,gtk_widget_should_layout(child)};
    if(values[1]) {
      GtkRequisition minimum,natural;
      gtk_widget_get_preferred_size(child,&minimum,&natural);
      values[2]=minimum.width; values[3]=minimum.height; values[4]=natural.width; values[5]=natural.height;
    }
    g_array_append_vals(input,values,6);
  }
  for(guint i=0;i<self->guides->len;i++) {
    GtkConstraintGuide *guide=g_ptr_array_index(self->guides,i);
    int sizes[6]={0,0,0,0,G_MAXINT,G_MAXINT};
    gtk_constraint_guide_get_min_size(guide,&sizes[0],&sizes[1]);
    gtk_constraint_guide_get_nat_size(guide,&sizes[2],&sizes[3]);
    gtk_constraint_guide_get_max_size(guide,&sizes[4],&sizes[5]);
    gint64 values[7]={(gint64)(gintptr)guide,gtk_constraint_guide_get_strength(guide),sizes[0],sizes[1],sizes[2],sizes[3],sizes[4]};
    g_array_append_vals(input,values,7);
    value=sizes[5]; g_array_append_val(input,value);
  }
  return input;
}
static gboolean sameInput(GArray *a,GArray *b)
{ return a && b && a->len==b->len && !memcmp(a->data,b->data,a->len*sizeof(gint64)); }

static void retainSolve(Solve *solve,BOOL retain)
{
  NSMutableArray *objects=[NSMutableArray arrayWithObject:solve->solver];
  [objects addObject:solve->container.width]; [objects addObject:solve->container.height];
  for(guint i=0;solve->storage && i<solve->storage->len;i++) {
    Item *item=&g_array_index(solve->storage,Item,i);
    [objects addObject:item->left]; [objects addObject:item->top];
    [objects addObject:item->width]; [objects addObject:item->height];
  }
  for(id object in objects) { if(retain) [object retain]; else [object release]; }
}
static void dropAllocation(GTK4NativeAutoLayout *self)
{
  if(self->allocation.solver) { retainSolve(&self->allocation,NO); solveFree(&self->allocation); }
  memset(&self->allocation,0,sizeof(Solve));
  if(self->allocationInput) g_array_unref(self->allocationInput);
  self->allocationInput=NULL;
}

/* Solves the allocation, with the kept solver when the input is the same.
 * The allocation is suggested just below required: when GTK allocates less
 * than the required minimum, children overflow (and are clipped) instead of
 * keeping a stale layout. */
static BOOL solveAllocation(GTK4NativeAutoLayout *self,GtkWidget *widget,int width,int height)
{
  GArray *input=allocationInput(self,widget);
  if(sameInput(input,self->allocationInput)) {
    g_array_unref(input);
    @try {
      [self->allocation.solver suggestEditVariable:self->allocation.container.width equals:width];
      [self->allocation.solver suggestEditVariable:self->allocation.container.height equals:height];
      return YES;
    } @catch(NSException *exception) {}
    dropAllocation(self);
    input=allocationInput(self,widget);
  }
  dropAllocation(self);
  Solve solve={0};
  if(!solveWithFallback(self,widget,&solve,-1,0,-1,0)) { solveFree(&solve); g_array_unref(input); return NO; }
  @try {
    id strength=strengthObject(ContainerPriority);
    for(int axis=0;axis<2;axis++) {
      id edit=[[ConstraintClass alloc] initEditConstraintWithVariable:axis?solve.container.height:solve.container.width strength:strength];
      [solve.solver addConstraint:edit];
      [edit release];
    }
    [solve.solver suggestEditVariable:solve.container.width equals:width];
    [solve.solver suggestEditVariable:solve.container.height equals:height];
  } @catch(NSException *exception) {
    solveFree(&solve); g_array_unref(input); return NO;
  }
  self->allocation=solve;
  retainSolve(&self->allocation,YES);
  self->allocationInput=input;
  return YES;
}

static void autoLayoutAllocate(GtkLayoutManager *manager,GtkWidget *widget,int width,int height,int baseline)
{
  GTK4NativeAutoLayout *self=(GTK4NativeAutoLayout *)manager;
  @autoreleasepool {
    BOOL solved=solveAllocation(self,widget,width,height);
    Solve check={0};
    BOOL checking=solved && g_getenv("GTK4_NATIVE_CHECK_SOLVER")
      && solveWithFallback(self,widget,&check,width,ContainerPriority,height,ContainerPriority);
    for(GtkWidget *child=gtk_widget_get_first_child(widget);child;child=gtk_widget_get_next_sibling(child)) {
      if(!gtk_widget_should_layout(child)) continue;
      GtkRequisition minimum;
      gtk_widget_get_preferred_size(child,&minimum,NULL);
      GtkAllocation allocation={0,0,minimum.width,minimum.height};
      Item *item=solved?g_hash_table_lookup(self->allocation.items,child):NULL;
      Item *expected=checking?g_hash_table_lookup(check.items,child):NULL;
      if(item && expected) {
        double a[4]={[item->left value],[item->top value],[item->width value],[item->height value]};
        double b[4]={[expected->left value],[expected->top value],[expected->width value],[expected->height value]};
        for(int i=0;i<4;i++) if(fabs(a[i]-b[i])>0.5) {
          g_warning("GTK4Native: kept solver of %s at %dx%d: %s %.1f,%.1f %.1fx%.1f, from scratch %.1f,%.1f %.1fx%.1f",
            G_OBJECT_TYPE_NAME(widget),width,height,G_OBJECT_TYPE_NAME(child),a[0],a[1],a[2],a[3],b[0],b[1],b[2],b[3]);
          break;
        }
      }
      if(item) {
        allocation.x=floor([item->left value]);
        allocation.y=floor([item->top value]);
        allocation.width=MAX(minimum.width,(int)ceil([item->width value]-0.001));
        allocation.height=MAX(minimum.height,(int)ceil([item->height value]-0.001));
      }
      gtk_widget_size_allocate(child,&allocation,-1);
    }
    solveFree(&check);
  }
}

static void autoLayoutFinalize(GObject *object)
{
  GTK4NativeAutoLayout *self=(GTK4NativeAutoLayout *)object;
  dropAllocation(self);
  g_ptr_array_unref(self->constraints);
  g_ptr_array_unref(self->guides);
  G_OBJECT_CLASS(gtk4_native_auto_layout_parent_class)->finalize(object);
}

static void gtk4_native_auto_layout_class_init(GTK4NativeAutoLayoutClass *cls)
{
  G_OBJECT_CLASS(cls)->finalize=autoLayoutFinalize;
  GTK_LAYOUT_MANAGER_CLASS(cls)->measure=autoLayoutMeasure;
  GTK_LAYOUT_MANAGER_CLASS(cls)->allocate=autoLayoutAllocate;
}

static void gtk4_native_auto_layout_init(GTK4NativeAutoLayout *self)
{
  self->constraints=g_ptr_array_new_with_free_func(g_object_unref);
  self->guides=g_ptr_array_new_with_free_func(g_object_unref);
}

gboolean GTK4NativeAutoLayoutIsNative(void)
{
  return solverAvailable() && !g_getenv("GTK4_NATIVE_GTK_CONSTRAINT_LAYOUT");
}

GtkLayoutManager *GTK4NativeAutoLayoutNew(void)
{
  if(!GTK4NativeAutoLayoutIsNative()) return gtk_constraint_layout_new();
  return g_object_new(gtk4_native_auto_layout_get_type(),NULL);
}

void GTK4NativeAutoLayoutAddConstraint(GtkLayoutManager *manager,GtkConstraint *constraint)
{
  if(GTK_IS_CONSTRAINT_LAYOUT(manager)) {
    gtk_constraint_layout_add_constraint(GTK_CONSTRAINT_LAYOUT(manager),constraint);
    return;
  }
  g_ptr_array_add(((GTK4NativeAutoLayout *)manager)->constraints,constraint);
  dropAllocation((GTK4NativeAutoLayout *)manager);
  gtk_layout_manager_layout_changed(manager);
}

void GTK4NativeAutoLayoutAddGuide(GtkLayoutManager *manager,GtkConstraintGuide *guide)
{
  if(GTK_IS_CONSTRAINT_LAYOUT(manager)) {
    gtk_constraint_layout_add_guide(GTK_CONSTRAINT_LAYOUT(manager),guide);
    return;
  }
  g_ptr_array_add(((GTK4NativeAutoLayout *)manager)->guides,guide);
  dropAllocation((GTK4NativeAutoLayout *)manager);
  gtk_layout_manager_layout_changed(manager);
}
