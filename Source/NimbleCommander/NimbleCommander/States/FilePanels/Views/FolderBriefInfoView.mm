// Copyright (C) 2026 Nimble Commander-Fork contributors. Subject to GNU General Public License version 3.
#include "FolderBriefInfoView.h"
#include "../Helpers/FolderBriefInfo.h"
#include <Base/dispatch_cpp.h>
#include <Utility/ByteCountFormatter.h>
#include <Utility/StringExtras.h>
#include <atomic>
#include <chrono>
#include <memory>

@interface NCFolderBriefInfoFlippedView : NSView
@end

@implementation NCFolderBriefInfoFlippedView
- (BOOL)isFlipped
{
    return YES;
}
@end

namespace {

constexpr std::chrono::milliseconds g_ContentsDelay{50};
constexpr std::chrono::milliseconds g_SizeDelay{150};
constexpr size_t g_PreviewItemLimit = 15;

NSTextField *MakeLabel()
{
    NSTextField *const field = [NSTextField labelWithString:@""];
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return field;
}

NSStackView *MakeColumn()
{
    NSStackView *const stack = [[NSStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    return stack;
}

void AddFullWidthRow(NSStackView *_column, NSView *_row)
{
    [_column addArrangedSubview:_row];
    [_row.widthAnchor constraintEqualToAnchor:_column.widthAnchor].active = YES;
}

NSStackView *MakeMetadataRow(NSString *_label, NSTextField *_value)
{
    NSTextField *const label = [NSTextField labelWithString:_label];
    label.textColor = NSColor.secondaryLabelColor;
    [label.widthAnchor constraintEqualToConstant:85].active = YES;
    NSStackView *const row = [NSStackView stackViewWithViews:@[label, _value]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeFirstBaseline;
    row.distribution = NSStackViewDistributionFill;
    return row;
}

} // namespace

@implementation NCFolderBriefInfoView {
    NSScrollView *m_Scroll;
    NSTextField *m_Path;
    NSTextField *m_Permissions;
    NSTextField *m_Size;
    NSTextField *m_Contents;
    NSStackView *m_Items;
    VFSListingPtr m_Listing;
    unsigned m_Index;
    bool m_ShowHidden;
    std::shared_ptr<std::atomic_bool> m_Cancelled;
}

- (instancetype)initWithFrame:(NSRect)_frame
{
    self = [super initWithFrame:_frame];
    if( !self )
        return nil;

    m_Scroll = [[NSScrollView alloc] initWithFrame:self.bounds];
    m_Scroll.translatesAutoresizingMaskIntoConstraints = NO;
    m_Scroll.hasVerticalScroller = YES;
    m_Scroll.autohidesScrollers = YES;
    m_Scroll.drawsBackground = NO;
    [self addSubview:m_Scroll];

    NSView *const document = [[NCFolderBriefInfoFlippedView alloc] initWithFrame:self.bounds];
    document.translatesAutoresizingMaskIntoConstraints = NO;
    m_Scroll.documentView = document;
    NSClipView *const clip = m_Scroll.contentView;

    NSStackView *const rows = MakeColumn();
    rows.spacing = 8;
    [document addSubview:rows];
    [NSLayoutConstraint activateConstraints:@[
        [m_Scroll.topAnchor constraintEqualToAnchor:self.topAnchor],
        [m_Scroll.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [m_Scroll.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [m_Scroll.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [document.topAnchor constraintEqualToAnchor:clip.topAnchor],
        [document.leadingAnchor constraintEqualToAnchor:clip.leadingAnchor],
        [document.trailingAnchor constraintEqualToAnchor:clip.trailingAnchor],
        [rows.topAnchor constraintEqualToAnchor:document.topAnchor constant:12],
        [rows.bottomAnchor constraintEqualToAnchor:document.bottomAnchor constant:-12],
        [rows.leadingAnchor constraintEqualToAnchor:document.leadingAnchor constant:12],
        [rows.trailingAnchor constraintEqualToAnchor:document.trailingAnchor constant:-12]
    ]];

    m_Path = MakeLabel();
    m_Path.lineBreakMode = NSLineBreakByTruncatingMiddle;
    m_Path.textColor = NSColor.secondaryLabelColor;
    AddFullWidthRow(rows, m_Path);
    m_Permissions = MakeLabel();
    m_Permissions.font = [NSFont monospacedSystemFontOfSize:NSFont.systemFontSize weight:NSFontWeightRegular];
    AddFullWidthRow(
        rows, MakeMetadataRow(NSLocalizedString(@"Permissions", "Folder preview permissions label"), m_Permissions));
    m_Size = MakeLabel();
    AddFullWidthRow(rows, MakeMetadataRow(NSLocalizedString(@"Size", "Folder preview recursive size label"), m_Size));
    m_Contents = MakeLabel();
    AddFullWidthRow(rows, m_Contents);
    m_Items = MakeColumn();
    m_Items.spacing = 4;
    AddFullWidthRow(rows, m_Items);
    return self;
}

- (void)cancelPendingPreview
{
    if( m_Cancelled )
        m_Cancelled->store(true, std::memory_order_relaxed);
}

- (void)viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];
    if( self.superview == nil ) {
        [self cancelPendingPreview];
        m_Listing.reset();
    }
}

- (void)dealloc
{
    [self cancelPendingPreview];
}

- (void)previewFolder:(const VFSListingItem &)_item showHidden:(bool)_show_hidden
{
    if( m_Listing == _item.Listing() && m_Index == _item.Index() && m_ShowHidden == _show_hidden )
        return;
    [self cancelPendingPreview];
    m_Listing = _item.Listing();
    m_Index = _item.Index();
    m_ShowHidden = _show_hidden;

    const auto &host = _item.Host();
    const auto path = _item.Path();
    m_Path.stringValue = [NSString stringWithUTF8StdString:path];
    m_Path.toolTip = m_Path.stringValue;
    m_Permissions.stringValue = [NSString stringWithUTF8StdString:nc::panel::FormatPosixPermissions(_item.UnixMode())];
    m_Size.stringValue = NSLocalizedString(@"Calculating…", "Folder preview recursive size pending");
    m_Contents.stringValue = NSLocalizedString(@"Loading contents…", "Folder preview contents pending");
    for( NSView *row in m_Items.arrangedSubviews ) {
        [m_Items removeArrangedSubview:row];
        [row removeFromSuperview];
    }
    [m_Scroll.contentView scrollToPoint:NSZeroPoint];
    [m_Scroll reflectScrolledClipView:m_Scroll.contentView];

    m_Cancelled = std::make_shared<std::atomic_bool>(false);
    const auto cancelled = [flag = m_Cancelled] { return flag->load(std::memory_order_relaxed); };
    __weak NCFolderBriefInfoView *const weak_self = self;
    const dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    dispatch_after(g_ContentsDelay, queue, [weak_self, cancelled, host, path, _show_hidden] {
        if( cancelled() )
            return;
        auto contents =
            nc::panel::CollectFolderDirectContents(*host, path, _show_hidden, g_PreviewItemLimit, cancelled);
        if( cancelled() )
            return;
        dispatch_to_main_queue([weak_self, cancelled, contents = std::move(contents)] {
            if( !cancelled() )
                [weak_self showContents:contents];
        });
    });
    dispatch_after(g_SizeDelay, queue, [weak_self, cancelled, host, path] {
        if( cancelled() )
            return;
        const auto size = host->CalculateDirectorySize(path, cancelled);
        if( cancelled() )
            return;
        dispatch_to_main_queue([weak_self, cancelled, size] {
            if( !cancelled() )
                [weak_self showSize:size];
        });
    });
}

- (void)showContents:(const std::expected<nc::panel::FolderDirectContents, nc::Error> &)_contents
{
    if( !_contents ) {
        m_Contents.stringValue = NSLocalizedString(@"Could not read contents", "Folder preview contents error");
        return;
    }
    const size_t total = _contents->folder_count + _contents->file_count;
    m_Contents.stringValue = total == 0
                                 ? NSLocalizedString(@"No items to preview", "Folder preview empty status")
                                 : [NSString stringWithFormat:NSLocalizedString(@"Folders %zu · Files %zu",
                                                                                "Folder preview direct item counts"),
                                                              _contents->folder_count,
                                                              _contents->file_count];

    for( const auto &item : _contents->preview_items ) {
        NSTextField *const label = MakeLabel();
        label.stringValue = [NSString stringWithUTF8StdString:item.name] ?: @"�";
        label.toolTip = label.stringValue;
        NSString *symbol;
        NSString *type;
        if( item.is_symlink ) {
            symbol = @"arrow.turn.up.right";
            type = NSLocalizedString(@"Symbolic link", "Folder preview item type");
        }
        else if( item.is_dir ) {
            symbol = @"folder";
            type = NSLocalizedString(@"Folder", "Folder preview item type");
        }
        else {
            symbol = @"doc";
            type = NSLocalizedString(@"File", "Folder preview item type");
        }
        NSImageView *const icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:symbol
                                                                            accessibilityDescription:type]];
        NSStackView *const row = [NSStackView stackViewWithViews:@[icon, label]];
        row.distribution = NSStackViewDistributionFill;
        AddFullWidthRow(m_Items, row);
    }
    if( total > _contents->preview_items.size() ) {
        NSTextField *const remaining = MakeLabel();
        remaining.textColor = NSColor.secondaryLabelColor;
        remaining.stringValue =
            [NSString stringWithFormat:NSLocalizedString(@"%zu more", "Folder preview omitted items"),
                                       total - _contents->preview_items.size()];
        AddFullWidthRow(m_Items, remaining);
    }
}

- (void)showSize:(const std::expected<uint64_t, nc::Error> &)_size
{
    m_Size.stringValue = _size ? ByteCountFormatter::Instance().ToNSString(*_size, ByteCountFormatter::Adaptive8)
                               : NSLocalizedString(@"Unavailable", "Folder preview size error");
}

@end
