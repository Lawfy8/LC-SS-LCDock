#import "LCDockSettingsPanel.h"
#import "LCDockRuntime.h"

@implementation LCDockSettingsPanel {
    UIScrollView *_scroll;
    UIStackView *_stack;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Dock 与星点";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"完成" style:UIBarButtonItemStyleDone target:self action:@selector(close)];
    _scroll = [UIScrollView new];
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_scroll];
    _stack = [[UIStackView alloc] initWithArrangedSubviews:@[]];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.spacing = 16;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_scroll addSubview:_stack];
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:16],
        [_scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [_scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [_scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_stack.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor],
        [_stack.leadingAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.leadingAnchor],
        [_stack.trailingAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.trailingAnchor],
        [_stack.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [_stack.widthAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.widthAnchor]
    ]];
    [self rebuild];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (UIView *)cardWithViews:(NSArray<UIView *> *)views {
    UIView *card = [UIView new];
    card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    card.layer.cornerRadius = 16;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16]
    ]];
    return card;
}

- (UIButton *)edgeButton:(NSString *)title value:(NSString *)edge {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    NSString *current = [NSUserDefaults.standardUserDefaults stringForKey:@"box.dock.edge"] ?: @"bottom";
    [button setTitleColor:[current isEqualToString:edge] ? UIColor.systemBlueColor : UIColor.labelColor forState:UIControlStateNormal];
    button.tag = [@[@"bottom", @"left", @"right"] indexOfObject:edge];
    [button addTarget:self action:@selector(edgeChanged:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UIView *)switchRow:(NSString *)title key:(NSString *)key {
    UILabel *label = [UILabel new];
    label.text = title;
    UISwitch *toggle = [UISwitch new];
    toggle.tag = (NSInteger)[key hash];
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:key];
    BOOL on = stored ? [stored boolValue] : [key isEqualToString:@"box.dock.breathing"];
    [toggle setOn:on animated:NO];
    [toggle addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
    UIView *row = [UIView new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    toggle.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:label]; [row addSubview:toggle];
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [label.centerYAnchor constraintEqualToAnchor:toggle.centerYAnchor],
        [toggle.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [toggle.topAnchor constraintEqualToAnchor:row.topAnchor],
        [toggle.bottomAnchor constraintEqualToAnchor:row.bottomAnchor]
    ]];
    return row;
}

- (UIView *)fractionRow {
    UILabel *label = [UILabel new];
    label.text = @"沿边位置";
    UISlider *slider = [UISlider new];
    slider.minimumValue = 0;
    slider.maximumValue = 1;
    slider.value = [NSUserDefaults.standardUserDefaults objectForKey:@"box.dock.fraction"] ? [NSUserDefaults.standardUserDefaults doubleForKey:@"box.dock.fraction"] : 0.5;
    [slider addTarget:self action:@selector(fractionChanged:) forControlEvents:UIControlEventValueChanged];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[label, slider]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 12;
    [label.widthAnchor constraintEqualToConstant:88].active = YES;
    return row;
}

- (void)rebuild {
    for (UIView *view in _stack.arrangedSubviews) { [_stack removeArrangedSubview:view]; [view removeFromSuperview]; }
    [_stack addArrangedSubview:[self cardWithViews:@[
        [self edgeButton:@"底部" value:@"bottom"],
        [self edgeButton:@"左侧" value:@"left"],
        [self edgeButton:@"右侧" value:@"right"]
    ]]];
    [_stack addArrangedSubview:[self cardWithViews:@[
        [self switchRow:@"液态玻璃" key:@"box.dock.liquidGlass"],
        [self switchRow:@"星点呼吸" key:@"box.dock.breathing"],
        [self switchRow:@"始终显示" key:@"box.dock.alwaysShow"]
    ]]];
    [_stack addArrangedSubview:[self cardWithViews:@[[self fractionRow]]]];
    UIButton *restore = [UIButton buttonWithType:UIButtonTypeSystem];
    [restore setTitle:@"恢复已隐藏的 Dock 应用" forState:UIControlStateNormal];
    [restore addTarget:self action:@selector(restoreHidden) forControlEvents:UIControlEventTouchUpInside];
    [_stack addArrangedSubview:[self cardWithViews:@[restore]]];
    UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
    [reset setTitle:@"恢复 Dock 默认设置" forState:UIControlStateNormal];
    [reset addTarget:self action:@selector(resetDefaults) forControlEvents:UIControlEventTouchUpInside];
    [_stack addArrangedSubview:[self cardWithViews:@[reset]]];
    UILabel *note = [UILabel new];
    note.text = @"由 LCFloatingMenu 的 LCOrbitMultitask 驱动真实多任务切换。任务图标长按可切换、结束或调整 Dock。";
    note.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    note.textColor = UIColor.secondaryLabelColor;
    note.numberOfLines = 0;
    [_stack addArrangedSubview:note];
    NSArray<NSDictionary *> *recent = [[LCDockRuntime sharedRuntime] recentTasks];
    NSUInteger runningCount = 0;
    for (NSDictionary *task in recent) if ([task[@"running"] boolValue]) runningCount++;
    UILabel *diag = [UILabel new];
    diag.text = [NSString stringWithFormat:@"状态：已加载 · 最近 %lu 项 · 运行中 %lu 项", (unsigned long)recent.count, (unsigned long)runningCount];
    diag.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    diag.textColor = UIColor.secondaryLabelColor;
    diag.numberOfLines = 0;
    [_stack addArrangedSubview:diag];
}

- (void)edgeChanged:(UIButton *)sender {
    NSString *edge = @[@"bottom", @"left", @"right"][sender.tag];
    [NSUserDefaults.standardUserDefaults setObject:edge forKey:@"box.dock.edge"];
    [self rebuild];
}

- (void)restoreHidden {
    [[LCDockRuntime sharedRuntime] restoreHidden];
}

- (void)fractionChanged:(UISlider *)sender {
    [NSUserDefaults.standardUserDefaults setDouble:sender.value forKey:@"box.dock.fraction"];
}

- (void)resetDefaults {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:@"box.dock.edge"];
    [defaults removeObjectForKey:@"box.dock.fraction"];
    [defaults removeObjectForKey:@"box.dock.liquidGlass"];
    [defaults removeObjectForKey:@"box.dock.breathing"];
    [defaults removeObjectForKey:@"box.dock.alwaysShow"];
    [self rebuild];
}

- (void)toggleChanged:(UISwitch *)sender {
    NSString *key = nil;
    for (NSString *candidate in @[@"box.dock.liquidGlass", @"box.dock.breathing", @"box.dock.alwaysShow"]) {
        if ((NSInteger)[candidate hash] == sender.tag) key = candidate;
    }
    if (key) [NSUserDefaults.standardUserDefaults setBool:sender.isOn forKey:key];
}
@end
