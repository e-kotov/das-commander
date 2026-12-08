// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "SettingsSearch.h"
#include "SettingsModernUI.h"
#include <Utility/ObjCpp.h>

#include <algorithm>
#include <cmath>
#include <vector>

@interface NCSettingsSearchEntry ()
- (instancetype)initWithKind:(NCSettingsSearchEntryKind)kind
                       title:(NSString *)title
              paneIdentifier:(NSString *)paneIdentifier
                   paneTitle:(NSString *)paneTitle
                       group:(NSString *)group
                        path:(NSArray<NSString *> *)path
                    keywords:(NSString *)keywords
                      target:(nullable NSView *)target
                    tabItems:(NSArray<NSTabViewItem *> *)tabItems;
@property(nonatomic, readonly) NSString *normalizedTitle;
@property(nonatomic, readonly) NSString *normalizedKeywords;
@property(nonatomic, readonly) NSString *normalizedContext;
/// For an item of an outline list: the item and its ancestors, outermost first.
@property(nonatomic) id outlineItem;
@property(nonatomic) NSArray *outlineAncestors;
@end

@implementation NCSettingsSearchEntry
@synthesize kind = _kind;
@synthesize title = _title;
@synthesize paneIdentifier = _paneIdentifier;
@synthesize paneTitle = _paneTitle;
@synthesize path = _path;
@synthesize breadcrumb = _breadcrumb;
@synthesize keywords = _keywords;
@synthesize target = _target;
@synthesize tabItems = _tabItems;
@synthesize normalizedTitle = _normalizedTitle;
@synthesize normalizedKeywords = _normalizedKeywords;
@synthesize normalizedContext = _normalizedContext;
@synthesize outlineItem = _outlineItem;
@synthesize outlineAncestors = _outlineAncestors;

- (instancetype)initWithKind:(NCSettingsSearchEntryKind)kind
                       title:(NSString *)title
              paneIdentifier:(NSString *)paneIdentifier
                   paneTitle:(NSString *)paneTitle
                       group:(NSString *)group
                        path:(NSArray<NSString *> *)path
                    keywords:(NSString *)keywords
                      target:(nullable NSView *)target
                    tabItems:(NSArray<NSTabViewItem *> *)tabItems
{
    self = [super init];
    if( self ) {
        _kind = kind;
        _title = [title copy];
        _paneIdentifier = [paneIdentifier copy];
        _paneTitle = [paneTitle copy];
        _path = [path copy];
        _keywords = [keywords copy];
        _target = target;
        _tabItems = [tabItems copy];
        if( kind == NCSettingsSearchEntryKindPane || kind == NCSettingsSearchEntryKindFilter )
            _breadcrumb = @"";
        else
            _breadcrumb = [[@[paneTitle] arrayByAddingObjectsFromArray:path] componentsJoinedByString:@" › "];
        _normalizedTitle = [NCSettingsSearch normalizedString:title];
        _normalizedKeywords = [NCSettingsSearch normalizedString:keywords];
        // The sidebar group, the pane and the sections narrow a query ("panels choose operations")
        _normalizedContext = [NCSettingsSearch
            normalizedString:[[@[group, paneTitle] arrayByAddingObjectsFromArray:path] componentsJoinedByString:@" "]];
    }
    return self;
}

- (NSString *)description
{
    return [NSString stringWithFormat:@"<%@ %ld \"%@\" in \"%@\">",
                                      self.className,
                                      static_cast<long>(_kind),
                                      _title,
                                      _breadcrumb.length ? _breadcrumb : _paneTitle];
}

@end

@interface NCSettingsSearchHighlightView : NSView
@end

@implementation NCSettingsSearchHighlightView

- (NSView *)hitTest:(NSPoint) [[maybe_unused]] point
{
    return nil;
}

- (BOOL)isOpaque
{
    return NO;
}

- (void)drawRect:(NSRect) [[maybe_unused]] dirtyRect
{
    const NSRect rect = NSInsetRect(self.bounds, 1.5, 1.5);
    NSBezierPath *const path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:6. yRadius:6.];
    [[NSColor.controlAccentColor colorWithAlphaComponent:0.14] setFill];
    [path fill];
    [NSColor.controlAccentColor setStroke];
    path.lineWidth = 2.;
    [path stroke];
}

@end

using nc::objc_cast;

namespace {

constexpr NSUInteger g_MinimumTitleLetters = 3;
constexpr NSUInteger g_MaximumResults = 60;
constexpr NSInteger g_MaximumOutlineItems = 2000;

NSString *CleanTitle(NSString *_text)
{
    if( _text == nil )
        return @"";
    NSArray<NSString *> *const parts =
        [_text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray<NSString *> *const words = [NSMutableArray array];
    for( NSString *part in parts )
        if( part.length != 0 )
            [words addObject:part];
    NSString *title = [words componentsJoinedByString:@" "];
    while( [title hasSuffix:@":"] || [title hasSuffix:@"："] )
        title = [title substringToIndex:title.length - 1];
    return title;
}

bool IsWorthIndexing(NSString *_title)
{
    NSUInteger letters = 0;
    NSCharacterSet *const letter_set = NSCharacterSet.letterCharacterSet;
    for( NSUInteger i = 0; i < _title.length && letters < g_MinimumTitleLetters; ++i )
        if( [letter_set characterIsMember:[_title characterAtIndex:i]] )
            ++letters;
    return letters >= g_MinimumTitleLetters;
}

bool IsBound(NSObject *_object, NSBindingName _binding)
{
    return [_object infoForBinding:_binding] != nil;
}

bool IsTabless(NSTabView *_tab_view)
{
    const NSTabViewType type = _tab_view.tabViewType;
    return type == NSNoTabsBezelBorder || type == NSNoTabsLineBorder || type == NSNoTabsNoBorder;
}

// Visits _view and everything below it. A tab view holds only its selected item's view as a
// subview, so its items' views are visited instead of its subviews.
template <typename F>
void ForEachDescendant(NSView *_view, F &_visit)
{
    _visit(_view);
    if( auto tab_view = objc_cast<NSTabView>(_view) ) {
        for( NSTabViewItem *item in tab_view.tabViewItems )
            if( item.view )
                ForEachDescendant(item.view, _visit);
        return;
    }
    for( NSView *subview in _view.subviews )
        ForEachDescendant(subview, _visit);
}

std::vector<NSSegmentedControl *> FindSegmentedControls(NSView *_root)
{
    std::vector<NSSegmentedControl *> controls;
    auto visit = [&](NSView *_view) {
        if( auto control = objc_cast<NSSegmentedControl>(_view) )
            controls.push_back(control);
    };
    ForEachDescendant(_root, visit);
    return controls;
}

// The segmented control the pane uses to switch the tab view, recognised by having the same labels.
NSSegmentedControl *SegmentedControlFor(NSTabView *_tab_view, const std::vector<NSSegmentedControl *> &_controls)
{
    const NSInteger count = _tab_view.numberOfTabViewItems;
    for( NSSegmentedControl *control : _controls ) {
        if( control.segmentCount != count )
            continue;
        bool same = true;
        for( NSInteger i = 0; i < count && same; ++i ) {
            NSString *const label = [control labelForSegment:i];
            same = label != nil && [label isEqualToString:[_tab_view tabViewItemAtIndex:i].label];
        }
        if( same )
            return control;
    }
    return nil;
}

bool IsFilterField(NSTextField *_field)
{
    if( !_field.isEditable || _field.delegate == nil )
        return false;
    if( [_field isKindOfClass:NSSearchField.class] )
        return true;
    NSString *const placeholder = [NCSettingsSearch normalizedString:_field.placeholderString ?: @""];
    return [placeholder isEqualToString:@"filter"] || [placeholder isEqualToString:@"search"];
}

NSView *ControlRightOfLabel(NSTextField *_label);

NCSettingsRow *OwningSettingsRow(NSTextField *_label)
{
    NSView *view = _label.superview;
    while( view ) {
        if( NCSettingsRow *const row = objc_cast<NCSettingsRow>(view) )
            return row.titleLabel == _label ? row : nil;
        view = view.superview;
    }
    return nil;
}

void AppendControlKeywords(NSView *_control, NSMutableArray<NSString *> *_words)
{
    if( !_control || _control.isHidden )
        return;
    if( _control.toolTip.length )
        [_words addObject:_control.toolTip];
    if( auto popup = objc_cast<NSPopUpButton>(_control) ) {
        for( NSMenuItem *item in popup.itemArray )
            if( !item.isSeparatorItem && item.title.length )
                [_words addObject:item.title];
    }
    else if( auto matrix = objc_cast<NSMatrix>(_control) ) {
        for( NSCell *cell in matrix.cells )
            if( cell.title.length )
                [_words addObject:cell.title];
    }
}

// What a label's control says about it without showing it: its tooltip, pop-up choices, or radio cells.
NSString *KeywordsForLabel(NSTextField *_label)
{
    NSMutableArray<NSString *> *const words = [NSMutableArray array];
    if( _label.toolTip.length )
        [words addObject:_label.toolTip];
    if( NCSettingsRow *const row = OwningSettingsRow(_label) ) {
        if( row.subtitleLabel && !row.subtitleLabel.isHidden && row.subtitleLabel.stringValue.length )
            [words addObject:row.subtitleLabel.stringValue];
        if( row.trailingView && ![row.trailingView isKindOfClass:NSControl.class] ) {
            if( row.trailingView.toolTip.length )
                [words addObject:row.trailingView.toolTip];
            for( NSView *sub in row.trailingView.subviews )
                AppendControlKeywords(sub, words);
        }
    }
    if( NSView *const control = ControlRightOfLabel(_label) )
        AppendControlKeywords(control, words);
    return [words componentsJoinedByString:@" "];
}

NSString *TitleOfOutlineItem(id _item)
{
    if( ![_item respondsToSelector:@selector(title)] )
        return nil;
    const id title = [_item valueForKey:@"title"];
    return [title isKindOfClass:NSString.class] ? CleanTitle(title) : nil;
}

struct Indexer {
    NSString *pane_identifier;
    NSString *pane_title;
    NSString *group = @"";
    std::vector<NSSegmentedControl *> segmented_controls;
    NSMutableArray<NCSettingsSearchEntry *> *entries = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    bool has_filter = false;

    NCSettingsSearchEntry *Add(NCSettingsSearchEntryKind _kind,
                               NSString *_title,
                               NSArray<NSString *> *_path,
                               NSString *_keywords,
                               NSView *_target,
                               NSArray<NSTabViewItem *> *_tabs)
    {
        NSString *const key = [NSString stringWithFormat:@"%ld\n%@\n%@",
                                                         static_cast<long>(_kind == NCSettingsSearchEntryKindFilter),
                                                         [_path componentsJoinedByString:@"\n"],
                                                         [NCSettingsSearch normalizedString:_title]];
        if( [seen containsObject:key] )
            return nil;
        [seen addObject:key];
        NCSettingsSearchEntry *const entry = [[NCSettingsSearchEntry alloc] initWithKind:_kind
                                                                                   title:_title
                                                                          paneIdentifier:pane_identifier
                                                                               paneTitle:pane_title
                                                                                   group:group
                                                                                    path:_path
                                                                                keywords:_keywords ?: @""
                                                                                  target:_target
                                                                                tabItems:_tabs];
        [entries addObject:entry];
        return entry;
    }

    // An outline list whose items have titles, like the Themes properties, is indexed through its
    // data source: its rows are the settings.
    void WalkOutline(NSOutlineView *_outline, NSArray<NSString *> *_path, NSArray<NSTabViewItem *> *_tabs)
    {
        const id<NSOutlineViewDataSource> source = _outline.dataSource;
        if( ![source respondsToSelector:@selector(outlineView:numberOfChildrenOfItem:)] ||
            ![source respondsToSelector:@selector(outlineView:child:ofItem:)] )
            return;
        NSInteger budget = g_MaximumOutlineItems;
        WalkOutlineItem(_outline, source, nil, @[], _path, _tabs, budget);
    }

    void WalkOutlineItem(NSOutlineView *_outline,
                         id<NSOutlineViewDataSource> _source,
                         id _item,
                         NSArray *_ancestors,
                         NSArray<NSString *> *_path,
                         NSArray<NSTabViewItem *> *_tabs,
                         NSInteger &_budget)
    {
        const NSInteger count = [_source outlineView:_outline numberOfChildrenOfItem:_item];
        for( NSInteger i = 0; i < count && _budget > 0; ++i ) {
            --_budget; // before descending, so that depth is bounded too
            const id child = [_source outlineView:_outline child:i ofItem:_item];
            NSString *const title = TitleOfOutlineItem(child);
            if( title == nil )
                continue;
            const bool is_group = [_source respondsToSelector:@selector(outlineView:isItemExpandable:)] &&
                                  [_source outlineView:_outline isItemExpandable:child];
            if( IsWorthIndexing(title) ) {
                NCSettingsSearchEntry *const entry =
                    Add(is_group ? NCSettingsSearchEntryKindSection : NCSettingsSearchEntryKindSetting,
                        title,
                        _path,
                        @"",
                        _outline,
                        _tabs);
                entry.outlineItem = child;
                entry.outlineAncestors = _ancestors;
            }
            if( is_group )
                WalkOutlineItem(_outline,
                                _source,
                                child,
                                [_ancestors arrayByAddingObject:child],
                                IsWorthIndexing(title) ? [_path arrayByAddingObject:title] : _path,
                                _tabs,
                                _budget);
        }
    }

    void Walk(NSView *_view, NSArray<NSString *> *_path, NSArray<NSTabViewItem *> *_tabs)
    {
        if( _view.isHidden )
            return;

        if( auto outline = objc_cast<NSOutlineView>(_view) ) {
            WalkOutline(outline, _path, _tabs);
            return;
        }

        // Rows of tables and the text of text views are data, not settings.
        if( [_view isKindOfClass:NSTableView.class] || [_view isKindOfClass:NSTableHeaderView.class] ||
            [_view isKindOfClass:NSTextView.class] || [_view isKindOfClass:NSCollectionView.class] ||
            [_view isKindOfClass:NSSegmentedControl.class] )
            return;

        if( auto tab_view = objc_cast<NSTabView>(_view) ) {
            WalkTabView(tab_view, _path, _tabs);
            return;
        }

        if( auto box = objc_cast<NSBox>(_view) ) {
            NSArray<NSString *> *path = _path;
            if( box.boxType != NSBoxSeparator && box.titlePosition != NSNoTitle ) {
                NSString *const title = CleanTitle(box.title);
                if( IsWorthIndexing(title) ) {
                    Add(NCSettingsSearchEntryKindSection, title, _path, box.toolTip, box, _tabs);
                    path = [_path arrayByAddingObject:title];
                }
            }
            if( box.contentView )
                Walk(box.contentView, path, _tabs);
            return;
        }

        if( auto card = objc_cast<NCSettingsCard>(_view) ) {
            NSArray<NSString *> *card_path = _path;
            // If an NCSettingsSectionHeader sits immediately above this card in a stack view,
            // include it as the breadcrumb section for all rows inside this card.
            if( NSStackView *const stack = objc_cast<NSStackView>(card.superview) ) {
                const NSUInteger idx = [stack.arrangedSubviews indexOfObjectIdenticalTo:card];
                if( idx != NSNotFound && idx > 0 ) {
                    if( auto header = objc_cast<NCSettingsSectionHeader>(stack.arrangedSubviews[idx - 1]) ) {
                        NSString *const title = CleanTitle(header.stringValue);
                        if( IsWorthIndexing(title) )
                            card_path = [_path arrayByAddingObject:title];
                    }
                }
            }
            for( NSView *subview in card.subviews )
                Walk(subview, card_path, _tabs);
            return;
        }

        if( auto header = objc_cast<NCSettingsSectionHeader>(_view) ) {
            NSString *const title = CleanTitle(header.stringValue);
            if( IsWorthIndexing(title) )
                Add(NCSettingsSearchEntryKindSection, title, _path, header.toolTip, header, _tabs);
            return;
        }

        if( [_view isKindOfClass:NCSettingsCaptionLabel.class] ) {
            // Row subtitles are already attached as keywords on their row's title label; footer
            // captions do not form standalone settings entries.
            return;
        }

        if( auto field = objc_cast<NSTextField>(_view) ) {
            if( IsFilterField(field) && !has_filter ) {
                has_filter = true;
                Add(NCSettingsSearchEntryKindFilter, pane_title, _path, @"", field, _tabs);
            }
            else if( !field.isEditable && !field.isBezeled && !IsBound(field, NSValueBinding) &&
                     !IsBound(field, NSDisplayPatternValueBinding) ) {
                NSString *const title = CleanTitle(field.stringValue);
                if( IsWorthIndexing(title) )
                    Add(NCSettingsSearchEntryKindSetting, title, _path, KeywordsForLabel(field), field, _tabs);
            }
            return;
        }

        if( auto button = objc_cast<NSButton>(_view) ) {
            // A pop-up button's title is its current value.
            if( [button isKindOfClass:NSPopUpButton.class] || IsBound(button, NSTitleBinding) )
                return;
            NSString *const title = CleanTitle(button.title);
            if( IsWorthIndexing(title) )
                Add(NCSettingsSearchEntryKindSetting, title, _path, button.toolTip, button, _tabs);
            return;
        }

        for( NSView *subview in _view.subviews )
            Walk(subview, _path, _tabs);
    }

    void WalkTabView(NSTabView *_tab_view, NSArray<NSString *> *_path, NSArray<NSTabViewItem *> *_tabs)
    {
        NSArray<NSTabViewItem *> *const items = _tab_view.tabViewItems;
        if( items.count == 1 ) {
            if( items.firstObject.view )
                Walk(items.firstObject.view, _path, [_tabs arrayByAddingObject:items.firstObject]);
            return;
        }
        // A tab view driven by something else, like the Layout details that follow the selected
        // layout, cannot be switched from here without changing what the pane shows: only what it
        // shows now is indexed, and revealing does not touch it.
        if( IsTabless(_tab_view) && SegmentedControlFor(_tab_view, segmented_controls) == nil ) {
            if( NSView *const shown = _tab_view.selectedTabViewItem.view )
                Walk(shown, _path, _tabs);
            return;
        }
        for( NSTabViewItem *item in items ) {
            NSString *const label = CleanTitle(item.label);
            NSArray<NSTabViewItem *> *const tabs = [_tabs arrayByAddingObject:item];
            NSArray<NSString *> *path = _path;
            if( IsWorthIndexing(label) ) {
                Add(NCSettingsSearchEntryKindSection, label, _path, item.toolTip, item.view, tabs);
                path = [_path arrayByAddingObject:label];
            }
            if( item.view )
                Walk(item.view, path, tabs);
        }
    }
};

// Words of _haystack (a normalized string) start with _word, or contain it when it is long enough.
bool WordMatches(NSString *_word, NSString *_haystack)
{
    if( _haystack.length == 0 )
        return false;
    NSString *const padded = [@" " stringByAppendingString:_haystack];
    if( [padded rangeOfString:[@" " stringByAppendingString:_word]].location != NSNotFound )
        return true;
    return _word.length >= 3 && [_haystack rangeOfString:_word].location != NSNotFound;
}

bool WordStartsAWord(NSString *_word, NSString *_haystack)
{
    NSString *const padded = [@" " stringByAppendingString:_haystack];
    return [padded rangeOfString:[@" " stringByAppendingString:_word]].location != NSNotFound;
}

int Score(NCSettingsSearchEntry *_entry, NSString *_query, NSArray<NSString *> *_words)
{
    NSString *const title = _entry.normalizedTitle;
    NSString *const keywords = _entry.normalizedKeywords;
    NSString *const context = _entry.normalizedContext;

    bool any_in_title_or_keywords = false;
    bool all_start_title_words = true;
    bool all_in_title = true;
    for( NSString *word in _words ) {
        const bool in_title = WordMatches(word, title);
        const bool in_keywords = WordMatches(word, keywords);
        if( !in_title && !in_keywords && !WordMatches(word, context) )
            return 0;
        any_in_title_or_keywords |= in_title || in_keywords;
        all_in_title &= in_title;
        all_start_title_words &= WordStartsAWord(word, title);
    }
    // The pane or section name alone would match every item inside it.
    if( !any_in_title_or_keywords )
        return 0;

    int score = 200;
    if( [title isEqualToString:_query] )
        score = 1000;
    else if( [title hasPrefix:_query] )
        score = 800;
    else if( all_start_title_words )
        score = 600;
    else if( all_in_title )
        score = 400;

    if( _entry.kind == NCSettingsSearchEntryKindPane )
        score += 60;
    else if( _entry.kind == NCSettingsSearchEntryKindSection )
        score += 30;
    // Prefer short, specific titles over sentences that happen to contain the words.
    score -= static_cast<int>(std::min<NSUInteger>(title.length, 120) / 4);
    return score;
}

NSView *ControlRightOfLabel(NSTextField *_label)
{
    NSView *const superview = _label.superview;
    if( superview == nil )
        return nil;
    if( NCSettingsRow *const row = OwningSettingsRow(_label) ) {
        NSView *const trailing = row.trailingView;
        if( trailing && !trailing.isHidden ) {
            if( [trailing isKindOfClass:NSControl.class] )
                return trailing;
            for( NSView *sub in trailing.subviews )
                if( !sub.isHidden && [sub isKindOfClass:NSControl.class] )
                    return sub;
        }
        return nil;
    }
    const NSRect frame = _label.frame;
    NSView *best = nil;
    for( NSView *sibling in superview.subviews ) {
        if( sibling == _label || sibling.isHidden || ![sibling isKindOfClass:NSControl.class] )
            continue;
        if( auto field = objc_cast<NSTextField>(sibling); field && !field.isEditable && !field.isBezeled )
            continue;
        const NSRect other = sibling.frame;
        if( NSMinX(other) < NSMaxX(frame) - 2. || NSMinX(other) > NSMaxX(frame) + 40. )
            continue;
        if( NSMidY(other) < NSMinY(frame) - 4. || NSMidY(other) > NSMaxY(frame) + 4. )
            continue;
        if( best == nil || NSMinX(other) < NSMinX(best.frame) )
            best = sibling;
    }
    return best;
}

// A section that is a whole tab page: switching to it is the answer, there is nothing to outline.
bool IsTabPage(NCSettingsSearchEntry *_entry)
{
    return _entry.kind == NCSettingsSearchEntryKindSection && _entry.outlineItem == nil &&
           ![_entry.target isKindOfClass:NSBox.class] && ![_entry.target isKindOfClass:NCSettingsSectionHeader.class];
}

// Where the entry is, in the pane's coordinates: the target, widened to the control right of a
// label; for an outline item, the visible part of its row.
NSRect TargetRect(NCSettingsSearchEntry *_entry, NSView *_pane_view)
{
    NSView *const target = _entry.target;
    if( target == nil || ![target isDescendantOf:_pane_view] )
        return NSZeroRect;

    if( auto label = objc_cast<NSTextField>(target) )
        if( NCSettingsRow *const row = OwningSettingsRow(label) )
            return [_pane_view convertRect:row.bounds fromView:row];

    if( auto outline = objc_cast<NSOutlineView>(target); outline && _entry.outlineItem ) {
        const NSInteger row = [outline rowForItem:_entry.outlineItem];
        if( row < 0 )
            return NSZeroRect;
        // The outline's own viewport, not visibleRect: that one is also clipped by the scroll view
        // around the pane, and the point here is to find what that one must scroll to.
        NSScrollView *const scroll = outline.enclosingScrollView;
        const NSRect viewport = scroll ? scroll.documentVisibleRect : outline.bounds;
        const NSRect row_rect = NSIntersectionRect([outline rectOfRow:row], viewport);
        if( NSIsEmptyRect(row_rect) )
            return NSZeroRect;
        return NSIntersectionRect(NSInsetRect([_pane_view convertRect:row_rect fromView:outline], -2., -1.),
                                  _pane_view.bounds);
    }

    NSRect rect = [_pane_view convertRect:target.bounds fromView:target];
    if( auto label = objc_cast<NSTextField>(target) ) {
        if( NSView *const control = ControlRightOfLabel(label) )
            rect = NSUnionRect(rect, [_pane_view convertRect:control.bounds fromView:control]);
    }
    return NSIntersectionRect(NSInsetRect(rect, -5., -3.), _pane_view.bounds);
}

} // namespace

@implementation NCSettingsSearch

+ (NSString *)normalizedString:(NSString *)_string
{
    NSString *const folded = [_string
        stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch
                            locale:nil];
    NSCharacterSet *const alnum = NSCharacterSet.alphanumericCharacterSet;
    NSMutableString *const result = [NSMutableString stringWithCapacity:folded.length];
    bool pending_space = false;
    for( NSUInteger i = 0; i < folded.length; ++i ) {
        const unichar c = [folded characterAtIndex:i];
        if( [alnum characterIsMember:c] ) {
            if( pending_space && result.length != 0 )
                [result appendString:@" "];
            pending_space = false;
            [result appendFormat:@"%C", c];
        }
        else {
            pending_space = true;
        }
    }
    return result;
}

+ (NSString *)breadcrumbForEntry:(NCSettingsSearchEntry *)_entry fittingWidth:(CGFloat)_width font:(NSFont *)_font
{
    if( _entry.breadcrumb.length == 0 )
        return @"";
    NSDictionary *const attributes = @{NSFontAttributeName: _font};
    const auto fits = [&](NSString *_text) { return std::ceil([_text sizeWithAttributes:attributes].width) <= _width; };
    if( fits(_entry.breadcrumb) )
        return _entry.breadcrumb;
    NSString *const separator = @" › ";
    NSArray<NSString *> *const path = _entry.path;
    if( path.count == 0 )
        return _entry.breadcrumb;
    // "Pane › … › inner sections", dropping the outer sections one by one; the innermost one stays.
    for( NSUInteger dropped = 1; dropped < path.count; ++dropped ) {
        NSArray<NSString *> *const kept = [path subarrayWithRange:NSMakeRange(dropped, path.count - dropped)];
        NSString *const candidate =
            [@[_entry.paneTitle, @"…", [kept componentsJoinedByString:separator]] componentsJoinedByString:separator];
        if( fits(candidate) )
            return candidate;
    }
    return [@[@"…", path.lastObject] componentsJoinedByString:separator];
}

+ (NSArray<NCSettingsSearchEntry *> *)entriesForPaneView:(NSView *)_pane_view
                                              identifier:(NSString *)_identifier
                                                   title:(NSString *)_title
{
    return [self entriesForPaneView:_pane_view identifier:_identifier title:_title group:nil];
}

+ (NSArray<NCSettingsSearchEntry *> *)entriesForPaneView:(NSView *)_pane_view
                                              identifier:(NSString *)_identifier
                                                   title:(NSString *)_title
                                                   group:(nullable NSString *)_group
{
    Indexer indexer;
    indexer.pane_identifier = _identifier;
    indexer.pane_title = _title;
    indexer.group = _group ?: @"";
    indexer.segmented_controls = FindSegmentedControls(_pane_view);
    indexer.Add(NCSettingsSearchEntryKindPane, _title, @[], _group ?: @"", nil, @[]);
    indexer.Walk(_pane_view, @[], @[]);
    return [indexer.entries copy];
}

+ (NSArray<NCSettingsSearchEntry *> *)resultsForQuery:(NSString *)_query
                                            inEntries:(NSArray<NCSettingsSearchEntry *> *)_entries
{
    NSString *const trimmed = [_query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if( trimmed.length == 0 )
        return @[];
    NSString *const query = [self normalizedString:_query];
    // Symbols alone, like "⌘[", match no setting but can still be looked up in a filter.
    NSArray<NSString *> *const words = query.length ? [query componentsSeparatedByString:@" "] : @[];

    struct Match {
        int score;
        NSUInteger order;
        NCSettingsSearchEntry *entry;
    };
    std::vector<Match> matches;
    NSMutableArray<NCSettingsSearchEntry *> *const filters = [NSMutableArray array];
    NSUInteger order = 0;
    for( NCSettingsSearchEntry *entry in _entries ) {
        if( entry.kind == NCSettingsSearchEntryKindFilter ) {
            [filters addObject:entry];
            continue;
        }
        if( words.count == 0 )
            continue;
        if( const int score = Score(entry, query, words); score > 0 )
            matches.push_back({.score = score, .order = order, .entry = entry});
        ++order;
    }
    std::ranges::stable_sort(matches, [](const Match &_lhs, const Match &_rhs) {
        if( _lhs.score != _rhs.score )
            return _lhs.score > _rhs.score;
        return _lhs.order < _rhs.order;
    });
    if( matches.size() > g_MaximumResults )
        matches.resize(g_MaximumResults);

    NSMutableArray<NCSettingsSearchEntry *> *const results = [NSMutableArray array];
    for( const Match &match : matches )
        [results addObject:match.entry];
    [results addObjectsFromArray:filters];
    return results;
}

+ (BOOL)canRevealEntry:(NCSettingsSearchEntry *)_entry inPaneView:(NSView *)_pane_view
{
    if( _entry.kind == NCSettingsSearchEntryKindPane )
        return YES;
    NSView *const target = _entry.target;
    if( target == nil )
        return NO;
    if( [target isDescendantOf:_pane_view] )
        return YES;
    // On a tab that is not selected yet, so outside the pane's views until revealed.
    NSView *const page = _entry.tabItems.lastObject.view;
    NSTabView *const tab_view = _entry.tabItems.firstObject.tabView;
    return page != nil && tab_view != nil && [tab_view isDescendantOf:_pane_view] && [target isDescendantOf:page];
}

+ (BOOL)revealEntry:(NCSettingsSearchEntry *)_entry inPaneView:(NSView *)_pane_view
{
    const auto segmented_controls = FindSegmentedControls(_pane_view);
    for( NSTabViewItem *item in _entry.tabItems ) {
        NSTabView *const tab_view = item.tabView;
        if( tab_view == nil )
            continue;
        const NSInteger index = [tab_view indexOfTabViewItem:item];
        if( index == NSNotFound )
            continue;
        if( NSSegmentedControl *const control = SegmentedControlFor(tab_view, segmented_controls);
            control && control.selectedSegment != index ) {
            control.selectedSegment = index;
            // Let the pane react as if the segment was clicked; it normally switches the tab itself.
            if( control.action )
                [NSApplication.sharedApplication sendAction:control.action to:control.target from:control];
        }
        if( tab_view.selectedTabViewItem != item )
            [tab_view selectTabViewItem:item];
    }

    [_pane_view layoutSubtreeIfNeeded];
    NSView *const target = _entry.target;
    if( target == nil || ![target isDescendantOf:_pane_view] )
        return _entry.kind == NCSettingsSearchEntryKindPane;
    if( auto outline = objc_cast<NSOutlineView>(target); outline && _entry.outlineItem ) {
        for( id ancestor in _entry.outlineAncestors )
            [outline expandItem:ancestor];
        const NSInteger row = [outline rowForItem:_entry.outlineItem];
        if( row < 0 )
            return NO;
        [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:false];
        [outline scrollRowToVisible:row];
    }
    else {
        [target scrollRectToVisible:target.bounds];
    }
    // The scrolls above move the closest scroll view only; the pane itself sits in a scroll view
    // too, which matters when the window is smaller than the pane.
    const NSRect rect = TargetRect(_entry, _pane_view);
    if( !NSIsEmptyRect(rect) && !IsTabPage(_entry) )
        [_pane_view scrollRectToVisible:NSInsetRect(rect, -8., -8.)];
    return YES;
}

+ (NSRect)highlightRectForEntry:(NCSettingsSearchEntry *)_entry inPaneView:(NSView *)_pane_view
{
    NSView *const target = _entry.target;
    if( target == nil || ![target isDescendantOf:_pane_view] || target.isHiddenOrHasHiddenAncestor )
        return NSZeroRect;
    if( _entry.kind == NCSettingsSearchEntryKindPane || IsTabPage(_entry) )
        return NSZeroRect;
    return TargetRect(_entry, _pane_view);
}

+ (void)flashEntry:(NCSettingsSearchEntry *)_entry inPaneView:(NSView *)_pane_view
{
    static __weak NCSettingsSearchHighlightView *g_Last;
    [g_Last removeFromSuperview];

    NSRect rect = [self highlightRectForEntry:_entry inPaneView:_pane_view];
    if( NSIsEmptyRect(rect) )
        return;

    // An outline row is outlined inside the outline view, so that the mark scrolls with the row.
    NSView *host = _pane_view;
    if( auto outline = objc_cast<NSOutlineView>(_entry.target); outline && _entry.outlineItem ) {
        host = outline;
        rect = NSInsetRect([outline rectOfRow:[outline rowForItem:_entry.outlineItem]], 1., 0.);
    }

    NCSettingsSearchHighlightView *const highlight = [[NCSettingsSearchHighlightView alloc] initWithFrame:rect];
    highlight.wantsLayer = true;
    [host addSubview:highlight positioned:NSWindowAbove relativeTo:nil];
    g_Last = highlight;

    __weak NCSettingsSearchHighlightView *const weak_highlight = highlight;
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
          NCSettingsSearchHighlightView *const view = weak_highlight;
          if( view == nil )
              return;
          [NSAnimationContext
              runAnimationGroup:^(NSAnimationContext *_context) {
                _context.duration = 0.5;
                view.animator.alphaValue = 0.;
              }
              completionHandler:^{
                [view removeFromSuperview];
              }];
        });
}

+ (void)applyQuery:(NSString *)_query toFilterEntry:(NCSettingsSearchEntry *)_entry
{
    auto field = objc_cast<NSTextField>(_entry.target);
    if( field == nil || _entry.kind != NCSettingsSearchEntryKindFilter )
        return;
    field.stringValue = _query;
    // Typing posts this notification; the field's delegate is registered for it.
    [NSNotificationCenter.defaultCenter postNotificationName:NSControlTextDidChangeNotification object:field];
}

@end
