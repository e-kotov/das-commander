// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "SettingsModernUI.h"
#include <Utility/ObjCpp.h>
#include <algorithm>
#include <cmath>

namespace {

constexpr CGFloat g_HorizontalMargin = 20.;
constexpr CGFloat g_TopMargin = 12.;
constexpr CGFloat g_BottomMargin = 20.;
constexpr CGFloat g_SectionSpacing = 18.;
constexpr CGFloat g_RowInsetX = 14.;
constexpr CGFloat g_RowInsetY = 9.;
constexpr CGFloat g_RowMinHeight = 36.;
constexpr CGFloat g_TitleTrailingGap = 16.;

void MigrateBinding(NSControl *_from, NSControl *_to, NSBindingName _binding)
{
    NSDictionary<NSBindingInfoKey, id> *const info = [_from infoForBinding:_binding];
    if( !info )
        return;
    const id observed = info[NSObservedObjectKey];
    NSString *const key_path = info[NSObservedKeyPathKey];
    NSDictionary<NSBindingOption, id> *const options = info[NSOptionsKey];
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
    [self addSubview:m_TitleLabel];

    if( _subtitle.length > 0 ) {
        m_SubtitleLabel = [NCSettingsCaptionLabel captionWithText:_subtitle];
        [m_SubtitleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                                  forOrientation:NSLayoutConstraintOrientationHorizontal];
        [m_SubtitleLabel setContentHuggingPriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:m_SubtitleLabel];
    }

    NSMutableArray<NSLayoutConstraint *> *const constraints = [NSMutableArray array];
    [constraints addObject:[self.heightAnchor constraintGreaterThanOrEqualToConstant:g_RowMinHeight]];
    [constraints addObject:[m_TitleLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor
                                                                      constant:g_RowInsetX]];

    if( m_SubtitleLabel ) {
        [constraints addObject:[m_TitleLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:g_RowInsetY]];
        [constraints addObject:[m_SubtitleLabel.leadingAnchor constraintEqualToAnchor:m_TitleLabel.leadingAnchor]];
        [constraints addObject:[m_SubtitleLabel.topAnchor constraintEqualToAnchor:m_TitleLabel.bottomAnchor
                                                                         constant:2.]];
        [constraints addObject:[m_SubtitleLabel.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor
                                                                                      constant:-g_RowInsetY]];
    }
    else {
        [constraints addObject:[m_TitleLabel.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor
                                                                                   constant:g_RowInsetY]];
        [constraints addObject:[m_TitleLabel.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor
                                                                                   constant:-g_RowInsetY]];
        [constraints addObject:[m_TitleLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]];
    }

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
        [constraints
            addObject:[m_TitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:m_TrailingView.leadingAnchor
                                                                            constant:-g_TitleTrailingGap]];
        if( m_SubtitleLabel ) {
            [constraints
                addObject:[m_SubtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:m_TrailingView.leadingAnchor
                                                                                   constant:-g_TitleTrailingGap]];
        }
    }
    else {
        [constraints addObject:[m_TitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor
                                                                                     constant:-g_RowInsetX]];
        if( m_SubtitleLabel ) {
            [constraints addObject:[m_SubtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor
                                                                                            constant:-g_RowInsetX]];
        }
    }

    [NSLayoutConstraint activateConstraints:constraints];
    return self;
}

- (void)updateWrapWidthForRowWidth:(CGFloat)_row_width
{
    CGFloat trailing_width = 0.;
    if( m_TrailingView ) {
        const CGFloat fitting = m_TrailingView.fittingSize.width;
        trailing_width = std::max<CGFloat>(fitting, m_TrailingView.frame.size.width) + g_TitleTrailingGap;
    }
    const CGFloat available = std::max<CGFloat>(140., _row_width - (g_RowInsetX * 2.) - trailing_width);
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
    bool m_HasSection;
}

- (instancetype)initWithInitialWidth:(CGFloat)_width
{
    self = [super initWithFrame:NSMakeRect(0., 0., _width, 100.)];
    if( self ) {
        m_Cards = [NSMutableArray array];
        m_Footers = [NSMutableArray array];
        m_FlexibleMinHeight = 0.;
        m_HasSection = false;

        m_Stack = [NSStackView stackViewWithViews:@[]];
        m_Stack.orientation = NSUserInterfaceLayoutOrientationVertical;
        m_Stack.alignment = NSLayoutAttributeLeading;
        m_Stack.spacing = 6.;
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
        if( constraint.firstItem == _view && constraint.secondItem == nil &&
            (constraint.firstAttribute == NSLayoutAttributeWidth ||
             constraint.firstAttribute == NSLayoutAttributeHeight) ) {
            [own addObject:constraint];
        }
    }
    [NSLayoutConstraint deactivateConstraints:own];
    _view.translatesAutoresizingMaskIntoConstraints = false;
}

NSSwitch *NCSettingsSwitchFromCheckbox(NSButton *_checkbox)
{
    NSSwitch *const sw = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    sw.translatesAutoresizingMaskIntoConstraints = false;
    sw.controlSize = NSControlSizeSmall;
    sw.state = _checkbox.state;
    sw.enabled = _checkbox.enabled;
    sw.toolTip = _checkbox.toolTip;

    MigrateBinding(_checkbox, sw, NSValueBinding);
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

NSButton *_Nullable NCSettingsFindButtonByTitle(NSView *_root, NSString *_title_substring)
{
    __block NSButton *found = nil;
    VisitDescendants(_root, ^(NSView *_view) {
      if( found )
          return;
      NSButton *const btn = nc::objc_cast<NSButton>(_view);
      if( !btn || [btn isKindOfClass:NSPopUpButton.class] )
          return;
      if( btn.title &&
          [btn.title rangeOfString:_title_substring options:NSCaseInsensitiveSearch].location != NSNotFound )
          found = btn;
    });
    return found;
}

NSTextField *_Nullable NCSettingsFindTextFieldByTitle(NSView *_root, NSString *_substring)
{
    __block NSTextField *found = nil;
    VisitDescendants(_root, ^(NSView *_view) {
      if( found )
          return;
      NSTextField *const tf = nc::objc_cast<NSTextField>(_view);
      if( !tf )
          return;
      if( tf.stringValue &&
          [tf.stringValue rangeOfString:_substring options:NSCaseInsensitiveSearch].location != NSNotFound ) {
          found = tf;
      }
    });
    return found;
}

NSStackView *NCSettingsTrailingCluster(NSArray<NSView *> *_views, CGFloat _spacing)
{
    for( NSView *v in _views )
        v.translatesAutoresizingMaskIntoConstraints = false;
    NSStackView *const stack = [NSStackView stackViewWithViews:_views];
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    stack.alignment = NSLayoutAttributeCenterY;
    stack.spacing = _spacing;
    stack.translatesAutoresizingMaskIntoConstraints = false;
    return stack;
}
