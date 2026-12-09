// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "SettingsModernUI.h"
#include <Utility/ObjCpp.h>
#include <algorithm>
#include <cmath>

@interface NCSettingsSwitchBoolValueTransformer : NSValueTransformer
@end

@implementation NCSettingsSwitchBoolValueTransformer

+ (Class)transformedValueClass
{
    return NSNumber.class;
}

+ (BOOL)allowsReverseTransformation
{
    return true;
}

- (id)transformedValue:(id)_value
{
    if( NSNumber *const n = nc::objc_cast<NSNumber>(_value) )
        return @(n.boolValue ? NSControlStateValueOn : NSControlStateValueOff);
    return @(NSControlStateValueOff);
}

- (id)reverseTransformedValue:(id)_value
{
    // NSSwitch pushes an integer NSNumber ('q') via NSValueBinding, whereas NCConfigObjCBridge
    // requires an explicit __NSCFBoolean ('c') to write a JSON boolean instead of a JSON integer.
    if( NSNumber *const n = nc::objc_cast<NSNumber>(_value) )
        return [NSNumber numberWithBool:n.integerValue != NSControlStateValueOff];
    return [NSNumber numberWithBool:false];
}

@end

namespace {

constexpr CGFloat g_HorizontalMargin = 20.;
constexpr CGFloat g_TopMargin = 12.;
constexpr CGFloat g_BottomMargin = 20.;
constexpr CGFloat g_SectionSpacing = 18.;
constexpr CGFloat g_RowInsetX = 14.;
constexpr CGFloat g_RowInsetY = 9.;
constexpr CGFloat g_RowMinHeight = 36.;
constexpr CGFloat g_TitleTrailingGap = 16.;

bool HasRealBindingOption(NSDictionary<NSBindingOption, id> *_options, NSBindingOption _key)
{
    const id value = _options[_key];
    return value != nil && value != NSNull.null;
}

void MigrateBinding(NSControl *_from, NSControl *_to, NSBindingName _binding, bool _ensure_bool_transformer = false)
{
    NSDictionary<NSBindingInfoKey, id> *const info = [_from infoForBinding:_binding];
    if( !info )
        return;
    const id observed = info[NSObservedObjectKey];
    NSString *const key_path = info[NSObservedKeyPathKey];
    NSDictionary<NSBindingOption, id> *options = info[NSOptionsKey];
    if( _ensure_bool_transformer && !HasRealBindingOption(options, NSValueTransformerBindingOption) &&
        !HasRealBindingOption(options, NSValueTransformerNameBindingOption) ) {
        NSMutableDictionary<NSBindingOption, id> *const mutable_opts =
            options ? [options mutableCopy] : [NSMutableDictionary dictionary];
        [mutable_opts removeObjectForKey:NSValueTransformerNameBindingOption];
        mutable_opts[NSValueTransformerBindingOption] = [NCSettingsSwitchBoolValueTransformer new];
        options = mutable_opts;
    }
    if( observed && key_path ) {
        [_to bind:_binding toObject:observed withKeyPath:key_path options:options];
    }
    [_from unbind:_binding];
}

void VisitDescendants(NSView *_root, void (^_visitor)(NSView *))
{
    if( !_root )
        return;
    _visitor(_root);
    if( NSTabView *const tv = nc::objc_cast<NSTabView>(_root) ) {
        for( NSTabViewItem *item in tv.tabViewItems )
            VisitDescendants(item.view, _visitor);
        return;
    }
    for( NSView *sub in _root.subviews )
        VisitDescendants(sub, _visitor);
}

void LinkRowAccessibility(NSTextField *_title_label,
                          NCSettingsCaptionLabel *_Nullable _subtitle_label,
                          NSView *_trailing)
{
    if( !_title_label || !_trailing )
        return;
    NSString *const help = (_subtitle_label && !_subtitle_label.isHidden && _subtitle_label.stringValue.length > 0)
                               ? _subtitle_label.stringValue
                               : nil;
    NSMutableArray<NSControl *> *const controls = [NSMutableArray array];
    if( NSControl *const direct = nc::objc_cast<NSControl>(_trailing) ) {
        [controls addObject:direct];
    }
    else {
        for( NSView *sub in _trailing.subviews ) {
            if( NSControl *const sub_ctrl = nc::objc_cast<NSControl>(sub) )
                [controls addObject:sub_ctrl];
        }
    }
    if( controls.count == 0 )
        return;

    for( NSControl *control in controls ) {
        control.accessibilityTitleUIElement = _title_label;
        const bool is_push_button =
            [control isKindOfClass:NSButton.class] && ![control isKindOfClass:NSPopUpButton.class];
        if( !is_push_button )
            control.accessibilityLabel = _title_label.stringValue;
        if( help && control.accessibilityHelp.length == 0 )
            control.accessibilityHelp = help;
    }
    _title_label.accessibilityServesAsTitleForUIElements = controls;
}

} // namespace

@implementation NCSettingsSectionHeader

+ (instancetype)headerWithTitle:(NSString *)_title
{
    NCSettingsSectionHeader *const label = [self labelWithString:_title];
    label.font = [NSFont systemFontOfSize:NSFont.systemFontSize weight:NSFontWeightSemibold];
    label.textColor = NSColor.labelColor;
    label.translatesAutoresizingMaskIntoConstraints = false;
    label.selectable = false;
    return label;
}

@end

@implementation NCSettingsCaptionLabel

+ (instancetype)captionWithText:(NSString *)_text
{
    NCSettingsCaptionLabel *const label = [self wrappingLabelWithString:_text];
    label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    label.textColor = NSColor.secondaryLabelColor;
    label.translatesAutoresizingMaskIntoConstraints = false;
    label.selectable = false;
    return label;
}

@end

@implementation NCSettingsRow {
    NSTextField *m_TitleLabel;
    NCSettingsCaptionLabel *m_SubtitleLabel;
    NSView *m_TrailingView;
}

@synthesize titleLabel = m_TitleLabel;
@synthesize subtitleLabel = m_SubtitleLabel;
@synthesize trailingView = m_TrailingView;

+ (instancetype)rowWithTitle:(NSString *)_title
                    subtitle:(nullable NSString *)_subtitle
                trailingView:(nullable NSView *)_trailing_view
{
    return [[self alloc] initWithTitle:_title subtitle:_subtitle trailingView:_trailing_view];
}

- (instancetype)initWithTitle:(NSString *)_title
                     subtitle:(nullable NSString *)_subtitle
                 trailingView:(nullable NSView *)_trailing_view
{
    self = [super initWithFrame:NSZeroRect];
    if( !self )
        return nil;

    self.translatesAutoresizingMaskIntoConstraints = false;

    m_TitleLabel = [NSTextField wrappingLabelWithString:_title];
    m_TitleLabel.font = [NSFont systemFontOfSize:NSFont.systemFontSize];
    m_TitleLabel.textColor = NSColor.labelColor;
    m_TitleLabel.translatesAutoresizingMaskIntoConstraints = false;
    m_TitleLabel.selectable = false;
    [m_TitleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                           forOrientation:NSLayoutConstraintOrientationHorizontal];
    [m_TitleLabel setContentHuggingPriority:NSLayoutPriorityDefaultLow
                             forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSMutableArray<NSView *> *const text_views = [NSMutableArray arrayWithObject:m_TitleLabel];
    if( _subtitle.length > 0 ) {
        m_SubtitleLabel = [NCSettingsCaptionLabel captionWithText:_subtitle];
        [m_SubtitleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                                  forOrientation:NSLayoutConstraintOrientationHorizontal];
        [m_SubtitleLabel setContentHuggingPriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
        [text_views addObject:m_SubtitleLabel];
    }

    // Host title and optional subtitle in a collapsing vertical stack so hiding subtitleLabel
    // removes its height cleanly and re-centers the title.
    NSStackView *const text_stack = [NSStackView stackViewWithViews:text_views];
    text_stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    text_stack.alignment = NSLayoutAttributeLeading;
    text_stack.spacing = 2.;
    text_stack.detachesHiddenViews = true;
    text_stack.translatesAutoresizingMaskIntoConstraints = false;
    [self addSubview:text_stack];

    NSMutableArray<NSLayoutConstraint *> *const constraints = [NSMutableArray array];
    [constraints addObject:[self.heightAnchor constraintGreaterThanOrEqualToConstant:g_RowMinHeight]];
    [constraints addObject:[text_stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:g_RowInsetX]];
    [constraints addObject:[text_stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]];
    [constraints addObject:[text_stack.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor
                                                                             constant:g_RowInsetY]];
    [constraints addObject:[text_stack.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor
                                                                             constant:-g_RowInsetY]];

    if( _trailing_view ) {
        m_TrailingView = _trailing_view;
        m_TrailingView.translatesAutoresizingMaskIntoConstraints = false;
        [m_TrailingView setContentHuggingPriority:NSLayoutPriorityRequired
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];
        [m_TrailingView setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                                 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:m_TrailingView];

        [constraints addObject:[m_TrailingView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor
                                                                             constant:-g_RowInsetX]];
        [constraints addObject:[m_TrailingView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]];
        [constraints addObject:[m_TrailingView.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor
                                                                                     constant:6.]];
        [constraints addObject:[m_TrailingView.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor
                                                                                     constant:-6.]];
        [constraints addObject:[text_stack.trailingAnchor constraintLessThanOrEqualToAnchor:m_TrailingView.leadingAnchor
                                                                                   constant:-g_TitleTrailingGap]];
    }
    else {
        [constraints addObject:[text_stack.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor
                                                                                   constant:-g_RowInsetX]];
    }

    [NSLayoutConstraint activateConstraints:constraints];
    if( m_TrailingView )
        LinkRowAccessibility(m_TitleLabel, m_SubtitleLabel, m_TrailingView);
    return self;
}

- (void)updateWrapWidthForRowWidth:(CGFloat)_row_width
{
    CGFloat trailing_width = 0.;
    if( m_TrailingView ) {
        const CGFloat fitting = m_TrailingView.fittingSize.width;
        const CGFloat effective = fitting > 0. ? fitting : m_TrailingView.frame.size.width;
        trailing_width = effective + g_TitleTrailingGap;
    }
    const CGFloat available = std::max<CGFloat>(80., _row_width - (g_RowInsetX * 2.) - trailing_width);
    m_TitleLabel.preferredMaxLayoutWidth = available;
    if( m_SubtitleLabel )
        m_SubtitleLabel.preferredMaxLayoutWidth = available;
}

@end

@implementation NCSettingsCard {
    NSStackView *m_Stack;
    NSMutableArray<NSView *> *m_Rows;
}

- (instancetype)initWithFrame:(NSRect)_frame
{
    self = [super initWithFrame:_frame];
    if( self ) {
        self.wantsLayer = true;
        self.layer.cornerRadius = 10.;
        self.layer.masksToBounds = true;
        self.layer.borderWidth = 1.;
        self.translatesAutoresizingMaskIntoConstraints = false;

        m_Rows = [NSMutableArray array];
        m_Stack = [NSStackView stackViewWithViews:@[]];
        m_Stack.orientation = NSUserInterfaceLayoutOrientationVertical;
        m_Stack.alignment = NSLayoutAttributeLeading;
        m_Stack.spacing = 0.;
        m_Stack.translatesAutoresizingMaskIntoConstraints = false;
        [self addSubview:m_Stack];
        [NSLayoutConstraint activateConstraints:@[
            [m_Stack.topAnchor constraintEqualToAnchor:self.topAnchor],
            [m_Stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [m_Stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [m_Stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        ]];
    }
    return self;
}

- (BOOL)wantsUpdateLayer
{
    return true;
}

- (void)updateLayer
{
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
      const bool dark = [self.effectiveAppearance
                            bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] ==
                        NSAppearanceNameDarkAqua;
      self.layer.backgroundColor = [NSColor colorWithWhite:dark ? 1. : 0. alpha:dark ? 0.05 : 0.03].CGColor;
      self.layer.borderColor = NSColor.separatorColor.CGColor;
    }];
}

+ (NSBox *)hairlineSeparator
{
    NSBox *const line = [[NSBox alloc] initWithFrame:NSZeroRect];
    line.boxType = NSBoxSeparator;
    line.translatesAutoresizingMaskIntoConstraints = false;
    return line;
}

- (void)addRow:(NSView *)_row
{
    if( m_Rows.count > 0 ) {
        NSView *const sep_wrap = [[NSView alloc] initWithFrame:NSZeroRect];
        sep_wrap.translatesAutoresizingMaskIntoConstraints = false;
        NSBox *const line = [NCSettingsCard hairlineSeparator];
        [sep_wrap addSubview:line];
        [NSLayoutConstraint activateConstraints:@[
            [line.leadingAnchor constraintEqualToAnchor:sep_wrap.leadingAnchor constant:g_RowInsetX],
            [line.trailingAnchor constraintEqualToAnchor:sep_wrap.trailingAnchor constant:-g_RowInsetX],
            [line.topAnchor constraintEqualToAnchor:sep_wrap.topAnchor],
            [line.bottomAnchor constraintEqualToAnchor:sep_wrap.bottomAnchor],
        ]];
        [m_Stack addArrangedSubview:sep_wrap];
        [sep_wrap.widthAnchor constraintEqualToAnchor:m_Stack.widthAnchor].active = true;
    }
    _row.translatesAutoresizingMaskIntoConstraints = false;
    [m_Rows addObject:_row];
    [m_Stack addArrangedSubview:_row];
    [_row.widthAnchor constraintEqualToAnchor:m_Stack.widthAnchor].active = true;
}

- (void)addRows:(NSArray<NSView *> *)_rows
{
    for( NSView *row in _rows )
        [self addRow:row];
}

- (void)updateWrapWidthsForCardWidth:(CGFloat)_card_width
{
    for( NSView *row in m_Rows ) {
        if( NCSettingsRow *const settings_row = nc::objc_cast<NCSettingsRow>(row) )
            [settings_row updateWrapWidthForRowWidth:_card_width];
    }
}

@end

@implementation NCSettingsFormView {
    NSStackView *m_Stack;
    NSMutableArray<NCSettingsCard *> *m_Cards;
    NSMutableArray<NCSettingsCaptionLabel *> *m_Footers;
    NSLayoutConstraint *m_WidthConstraint;
    NSLayoutConstraint *m_FlexibleConstraint;
    CGFloat m_FlexibleMinHeight;
    CGFloat m_LastMinHeight;
    bool m_HasSection;
}

- (instancetype)initWithInitialWidth:(CGFloat)_width
{
    self = [super initWithFrame:NSMakeRect(0., 0., _width, 100.)];
    if( self ) {
        m_Cards = [NSMutableArray array];
        m_Footers = [NSMutableArray array];
        m_FlexibleMinHeight = 0.;
        m_LastMinHeight = 0.;
        m_HasSection = false;

        m_Stack = [NSStackView stackViewWithViews:@[]];
        m_Stack.orientation = NSUserInterfaceLayoutOrientationVertical;
        m_Stack.alignment = NSLayoutAttributeLeading;
        m_Stack.spacing = 6.;
        m_Stack.detachesHiddenViews = true;
        m_Stack.translatesAutoresizingMaskIntoConstraints = false;
        [self addSubview:m_Stack];
        [NSLayoutConstraint activateConstraints:@[
            [m_Stack.topAnchor constraintEqualToAnchor:self.topAnchor constant:g_TopMargin],
            [m_Stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:g_HorizontalMargin],
            [m_Stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-g_HorizontalMargin],
            [m_Stack.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor constant:-g_BottomMargin],
        ]];
    }
    return self;
}

- (BOOL)isFlipped
{
    return true;
}

- (void)addSectionWithTitle:(nullable NSString *)_title card:(NCSettingsCard *)_card footer:(nullable NSString *)_footer
{
    if( m_HasSection && m_Stack.arrangedSubviews.count > 0 )
        [m_Stack setCustomSpacing:g_SectionSpacing afterView:m_Stack.arrangedSubviews.lastObject];
    m_HasSection = true;

    if( _title.length > 0 ) {
        NCSettingsSectionHeader *const header = [NCSettingsSectionHeader headerWithTitle:_title];
        [m_Stack addArrangedSubview:header];
        [m_Stack setCustomSpacing:6. afterView:header];
    }

    [m_Cards addObject:_card];
    [m_Stack addArrangedSubview:_card];
    [_card.widthAnchor constraintEqualToAnchor:m_Stack.widthAnchor].active = true;

    if( _footer.length > 0 ) {
        NCSettingsCaptionLabel *const caption = [NCSettingsCaptionLabel captionWithText:_footer];
        [m_Footers addObject:caption];
        [m_Stack addArrangedSubview:caption];
        [caption.widthAnchor constraintEqualToAnchor:m_Stack.widthAnchor].active = true;
    }
}

- (void)addFullWidthView:(NSView *)_view topSpacing:(CGFloat)_top_spacing
{
    if( m_Stack.arrangedSubviews.count > 0 && _top_spacing >= 0. )
        [m_Stack setCustomSpacing:_top_spacing afterView:m_Stack.arrangedSubviews.lastObject];
    m_HasSection = true;
    _view.translatesAutoresizingMaskIntoConstraints = false;
    if( NCSettingsCard *const card = nc::objc_cast<NCSettingsCard>(_view) )
        [m_Cards addObject:card];
    else if( NCSettingsCaptionLabel *const caption = nc::objc_cast<NCSettingsCaptionLabel>(_view) )
        [m_Footers addObject:caption];
    [m_Stack addArrangedSubview:_view];
    [_view.widthAnchor constraintEqualToAnchor:m_Stack.widthAnchor].active = true;
}

- (void)setFlexibleHeightConstraint:(NSLayoutConstraint *)_constraint minimumHeight:(CGFloat)_min_height
{
    m_FlexibleConstraint = _constraint;
    m_FlexibleMinHeight = _min_height;
}

- (void)settingsLayoutForWidth:(CGFloat)_width minimumHeight:(CGFloat)_minimum_height
{
    m_LastMinHeight = _minimum_height;
    const CGFloat clamped_width = std::max<CGFloat>(360., std::floor(_width));
    const CGFloat content_width = std::max<CGFloat>(300., clamped_width - (g_HorizontalMargin * 2.));

    for( NCSettingsCard *card in m_Cards )
        [card updateWrapWidthsForCardWidth:content_width];
    for( NCSettingsCaptionLabel *footer in m_Footers )
        footer.preferredMaxLayoutWidth = content_width;

    if( m_FlexibleConstraint )
        m_FlexibleConstraint.constant = m_FlexibleMinHeight;

    if( !m_WidthConstraint ) {
        m_WidthConstraint = [m_Stack.widthAnchor constraintEqualToConstant:content_width];
        m_WidthConstraint.priority = NSLayoutPriorityRequired;
    }
    else {
        m_WidthConstraint.constant = content_width;
    }
    m_WidthConstraint.active = true;
    [m_Stack layoutSubtreeIfNeeded];
    const CGFloat natural_height = std::ceil(m_Stack.fittingSize.height) + g_TopMargin + g_BottomMargin;

    CGFloat final_height = natural_height;
    if( m_FlexibleConstraint && _minimum_height > natural_height ) {
        m_FlexibleConstraint.constant = m_FlexibleMinHeight + (_minimum_height - natural_height);
        final_height = _minimum_height;
    }
    m_WidthConstraint.active = false;

    const NSSize target = NSMakeSize(clamped_width, std::max<CGFloat>(final_height, 100.));
    if( !NSEqualSizes(self.frame.size, target) )
        [self setFrameSize:target];
    [self layoutSubtreeIfNeeded];
}

- (void)relayout
{
    if( self.frame.size.width > 0. )
        [self settingsLayoutForWidth:self.frame.size.width minimumHeight:m_LastMinHeight];
}

@end

@implementation NCSettingsResponsiveContainerView {
    NSView *m_Content;
    CGFloat m_MinWidth;
    CGFloat m_MinHeight;
    NSEdgeInsets m_Insets;
}

- (instancetype)initWithContentView:(NSView *)_content
                       minimumWidth:(CGFloat)_min_width
                      minimumHeight:(CGFloat)_min_height
                             insets:(NSEdgeInsets)_insets
{
    self = [super initWithFrame:NSMakeRect(0.,
                                           0.,
                                           _min_width + _insets.left + _insets.right,
                                           _min_height + _insets.top + _insets.bottom)];
    if( self ) {
        m_Content = _content;
        m_MinWidth = _min_width;
        m_MinHeight = _min_height;
        m_Insets = _insets;
        m_Content.translatesAutoresizingMaskIntoConstraints = true;
        m_Content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        m_Content.frame = NSMakeRect(_insets.left, _insets.bottom, _min_width, _min_height);
        [self addSubview:m_Content];
    }
    return self;
}

- (void)settingsLayoutForWidth:(CGFloat)_width minimumHeight:(CGFloat)_minimum_height
{
    const CGFloat w = std::max<CGFloat>(m_MinWidth + m_Insets.left + m_Insets.right, std::floor(_width));
    const CGFloat h = std::max<CGFloat>(m_MinHeight + m_Insets.top + m_Insets.bottom, std::floor(_minimum_height));
    if( !NSEqualSizes(self.frame.size, NSMakeSize(w, h)) )
        [self setFrameSize:NSMakeSize(w, h)];
    m_Content.frame = NSMakeRect(
        m_Insets.left, m_Insets.bottom, w - m_Insets.left - m_Insets.right, h - m_Insets.top - m_Insets.bottom);
    [self layoutSubtreeIfNeeded];
}

@end

void NCSettingsDetach(NSView *_view)
{
    [_view removeFromSuperview];
    NSMutableArray<NSLayoutConstraint *> *const own = [NSMutableArray array];
    for( NSLayoutConstraint *constraint in _view.constraints ) {
        // Only remove explicit XIB/user constraints, never AppKit's internal NSContentSizeLayoutConstraint
        // or NSAutoresizingMaskLayoutConstraint subclasses created during prior layout passes.
        if( [constraint isMemberOfClass:NSLayoutConstraint.class] && constraint.firstItem == _view &&
            constraint.secondItem == nil &&
            (constraint.firstAttribute == NSLayoutAttributeWidth ||
             constraint.firstAttribute == NSLayoutAttributeHeight) ) {
            [own addObject:constraint];
        }
    }
    [NSLayoutConstraint deactivateConstraints:own];
    _view.translatesAutoresizingMaskIntoConstraints = false;
    [_view invalidateIntrinsicContentSize];
}

NSSwitch *NCSettingsSwitchFromCheckbox(NSButton *_checkbox)
{
    NSSwitch *const sw = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    sw.translatesAutoresizingMaskIntoConstraints = false;
    sw.controlSize = NSControlSizeSmall;
    sw.state = _checkbox.state;
    sw.enabled = _checkbox.enabled;
    sw.toolTip = _checkbox.toolTip;
    if( _checkbox.accessibilityLabel.length > 0 )
        sw.accessibilityLabel = _checkbox.accessibilityLabel;
    else if( _checkbox.title.length > 0 )
        sw.accessibilityLabel = _checkbox.title;
    if( _checkbox.accessibilityHelp.length > 0 )
        sw.accessibilityHelp = _checkbox.accessibilityHelp;
    else if( _checkbox.toolTip.length > 0 )
        sw.accessibilityHelp = _checkbox.toolTip;

    MigrateBinding(_checkbox, sw, NSValueBinding, /*_ensure_bool_transformer=*/true);
    MigrateBinding(_checkbox, sw, NSEnabledBinding);
    MigrateBinding(_checkbox, sw, NSHiddenBinding);

    if( _checkbox.target && _checkbox.action ) {
        sw.target = _checkbox.target;
        sw.action = _checkbox.action;
        _checkbox.target = nil;
        _checkbox.action = nil;
    }
    return sw;
}

NSControl *_Nullable NCSettingsFindControlByBinding(NSView *_root,
                                                    NSBindingName _binding_name,
                                                    NSString *_keypath_substring)
{
    __block NSControl *found = nil;
    VisitDescendants(_root, ^(NSView *_view) {
      if( found )
          return;
      NSControl *const control = nc::objc_cast<NSControl>(_view);
      if( !control )
          return;
      NSDictionary<NSBindingInfoKey, id> *const info = [control infoForBinding:_binding_name];
      NSString *const keypath = info[NSObservedKeyPathKey];
      if( keypath && [keypath rangeOfString:_keypath_substring].location != NSNotFound )
          found = control;
    });
    return found;
}

NSControl *_Nullable NCSettingsFindControlByAction(NSView *_root, SEL _action)
{
    if( !_action )
        return nil;
    __block NSControl *found = nil;
    VisitDescendants(_root, ^(NSView *_view) {
      if( found )
          return;
      NSControl *const control = nc::objc_cast<NSControl>(_view);
      if( control && control.action == _action )
          found = control;
    });
    return found;
}

NSButton *_Nullable NCSettingsFindButtonByAction(NSView *_root, SEL _action)
{
    if( !_action )
        return nil;
    __block NSButton *found = nil;
    VisitDescendants(_root, ^(NSView *_view) {
      if( found )
          return;
      NSButton *const btn = nc::objc_cast<NSButton>(_view);
      if( !btn || [btn isKindOfClass:NSPopUpButton.class] )
          return;
      if( btn.action == _action )
          found = btn;
    });
    return found;
}

NSButton *_Nullable NCSettingsFindUnboundActionlessCheckbox(NSView *_root)
{
    __block NSButton *found = nil;
    VisitDescendants(_root, ^(NSView *_view) {
      if( found )
          return;
      NSButton *const btn = nc::objc_cast<NSButton>(_view);
      if( !btn || [btn isKindOfClass:NSPopUpButton.class] )
          return;
      if( btn.action == nil && [btn infoForBinding:NSValueBinding] == nil )
          found = btn;
    });
    return found;
}

NSStackView *NCSettingsTrailingCluster(NSArray<NSView *> *_views, CGFloat _spacing)
{
    for( NSView *v in _views ) {
        v.translatesAutoresizingMaskIntoConstraints = false;
        [v setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [v setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    NSStackView *const stack = [NSStackView stackViewWithViews:_views];
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    stack.alignment = NSLayoutAttributeCenterY;
    stack.spacing = _spacing;
    [stack setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    stack.translatesAutoresizingMaskIntoConstraints = false;
    return stack;
}
