// Copyright (C) 2013-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include "PreferencesWindowViewerTab.h"
#include <Config/Config.h>
#include <Utility/FontExtras.h>
#include <Viewer/History.h>
#include <Viewer/UltraViewer.h>
#include "Utility/Encodings.h"
#include "../Bootstrap/Config.h"
#include "../States/InternalViewer/ViewerPresentation.h"
#include <Utility/ObjCpp.h>
#include <algorithm>
#include <array>
#include <vector>

static const auto g_ConfigDefaultEncoding = "viewer.defaultEncoding";

namespace {

constexpr std::array<int, 6> g_KeptQuickLookChoices = {0, 5, 10, 20, 30, 50};

NSTextField *QuickLookCachingNote(NSString *_text)
{
    NSTextField *const label = [NSTextField wrappingLabelWithString:_text];
    label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    label.textColor = NSColor.secondaryLabelColor;
    return label;
}

NSString *QuickLookKeptTitle(int _count)
{
    if( _count == 0 )
        return NSLocalizedString(@"None", "Viewer Quick Look caching: keep no previews");
    return [NSString stringWithFormat:@"%d", _count];
}

} // namespace

@interface PreferencesBoolToNumberValueTransformer : NSValueTransformer
@end

@implementation PreferencesBoolToNumberValueTransformer
+ (Class)transformedValueClass
{
    return NSNumber.class;
}
+ (BOOL)allowsReverseTransformation
{
    return true;
}

- (id)transformedValue:(id)value
{
    if( auto n = nc::objc_cast<NSNumber>(value) )
        return [NSNumber numberWithInt:n.boolValue ? 1 : 0];
    return nil;
}

- (id)reverseTransformedValue:(id)value
{
    if( auto n = nc::objc_cast<NSNumber>(value) )
        return [NSNumber numberWithBool:n.intValue != 0];
    return nil;
}
@end

@interface PreferencesWindowViewerTab ()

@property(nonatomic) IBOutlet NSPopUpButton *DefaultEncoding;

@end

@implementation PreferencesWindowViewerTab {
    nc::viewer::History *m_History;
    std::vector<nc::config::Token> m_QuickLookObservations;
    NSButton *m_PrepareQuickLook;
    NSPopUpButton *m_KeptQuickLook;
    NSButton *m_QuickLookLowPower;
}
@synthesize DefaultEncoding;

- (instancetype)initWithHistory:(nc::viewer::History &)_history
{
    self = [super initWithNibName:NSStringFromClass(self.class) bundle:nil];
    if( self ) {
        m_History = &_history;
    }
    return self;
}

- (id)initWithNibName:(NSString *) [[maybe_unused]] _nibNameOrNil bundle:(NSBundle *) [[maybe_unused]] _nibBundleOrNil
{
    assert(0);
    return nil;
}

- (NSInteger)viewerPresentation
{
    return static_cast<NSInteger>(nc::viewer::ConfiguredViewerPresentation(GlobalConfig()));
}

- (void)setViewerPresentation:(NSInteger)_presentation
{
    auto &config = GlobalConfig();
    config.Set(nc::viewer::PresentationConfigKey, static_cast<int>(_presentation));
    if( _presentation != static_cast<NSInteger>(nc::viewer::Presentation::OppositePanel) )
        config.Set("viewer.modalMode", _presentation == static_cast<NSInteger>(nc::viewer::Presentation::SameWindow));
}

- (void)loadView
{
    [super loadView];

    for( const auto &i : nc::utility::LiteralEncodingsList() )
        [self.DefaultEncoding addItemWithTitle:(__bridge NSString *)i.second];
    nc::utility::Encoding default_encoding =
        nc::utility::EncodingFromName(GlobalConfig().GetString(g_ConfigDefaultEncoding).c_str());
    if( default_encoding == nc::utility::Encoding::ENCODING_INVALID )
        default_encoding =
            nc::utility::Encoding::ENCODING_MACOS_ROMAN_WESTERN; // this should not happen, but just to be sure

    for( const auto &i : nc::utility::LiteralEncodingsList() )
        if( i.first == default_encoding ) {
            [self.DefaultEncoding selectItemWithTitle:(__bridge NSString *)i.second];
            break;
        }

    [self.view layoutSubtreeIfNeeded];
    [self attachQuickLookCachingSection];
}

- (void)attachQuickLookCachingSection
{
    using namespace nc::viewer::ultra;

    NSView *const legacy = self.view;
    const NSSize legacy_size = legacy.frame.size;
    NSView *const container =
        [[NSView alloc] initWithFrame:NSMakeRect(0, 0, legacy_size.width, legacy_size.height + 245)];

    legacy.translatesAutoresizingMaskIntoConstraints = false;
    [container addSubview:legacy];

    NSBox *const divider = [[NSBox alloc] initWithFrame:NSZeroRect];
    divider.boxType = NSBoxSeparator;
    divider.translatesAutoresizingMaskIntoConstraints = false;
    [container addSubview:divider];

    NSTextField *const section_title =
        [NSTextField labelWithString:NSLocalizedString(@"Quick Look caching", "Viewer settings section title")];
    section_title.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];

    NSTextField *const intro = QuickLookCachingNote(
        NSLocalizedString(@"Keep slow Quick Look previews ready (EPUB books, Word, Excel and PowerPoint files, "
                          @"and PDFs from 20 MB) so the Viewer shows them immediately.",
                          "Viewer Quick Look caching introduction"));

    m_PrepareQuickLook = [NSButton
        checkboxWithTitle:NSLocalizedString(@"Prepare slow Quick Look previews in the background", "Viewer setting")
                   target:self
                   action:@selector(prepareQuickLookChanged:)];
    NSTextField *const prepare_note = QuickLookCachingNote(
        NSLocalizedString(@"Starts loading while the cursor rests on a slow file that opens in Quick Look mode. "
                          @"Books start loading at most every 10 seconds.",
                          "Viewer Quick Look caching note"));

    NSTextField *const kept_label =
        [NSTextField labelWithString:NSLocalizedString(@"Keep recent previews ready:", "Viewer setting")];
    m_KeptQuickLook = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:false];
    m_KeptQuickLook.target = self;
    m_KeptQuickLook.action = @selector(keptQuickLookChanged:);
    NSTextField *const kept_note = QuickLookCachingNote(
        NSLocalizedString(@"A kept book or large document can use 50–600 MB of memory. Kept previews are dropped "
                          @"after 5 minutes unused, when the file changes or its disk is ejected, or under memory "
                          @"pressure.",
                          "Viewer Quick Look caching note"));

    m_QuickLookLowPower = [NSButton checkboxWithTitle:NSLocalizedString(@"Also in Low Power Mode", "Viewer setting")
                                               target:self
                                               action:@selector(quickLookLowPowerChanged:)];
    NSTextField *const low_power_note = QuickLookCachingNote(NSLocalizedString(
        @"Otherwise nothing is prepared or kept while Low Power Mode is on.", "Viewer Quick Look caching note"));

    for( NSView *const v : @[
             section_title,
             intro,
             m_PrepareQuickLook,
             prepare_note,
             kept_label,
             m_KeptQuickLook,
             kept_note,
             m_QuickLookLowPower,
             low_power_note
         ] ) {
        v.translatesAutoresizingMaskIntoConstraints = false;
        [container addSubview:v];
    }

    constexpr CGFloat margin = 20;
    constexpr CGFloat note_indent = 20;
    intro.preferredMaxLayoutWidth = legacy_size.width - (margin * 2);
    for( NSTextField *const note : @[prepare_note, kept_note, low_power_note] )
        note.preferredMaxLayoutWidth = legacy_size.width - (margin * 2) - note_indent;

    [NSLayoutConstraint activateConstraints:@[
        [legacy.topAnchor constraintEqualToAnchor:container.topAnchor],
        [legacy.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [legacy.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [legacy.heightAnchor constraintEqualToConstant:legacy_size.height],

        [divider.topAnchor constraintEqualToAnchor:legacy.bottomAnchor constant:8],
        [divider.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:margin],
        [divider.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-margin],

        [section_title.topAnchor constraintEqualToAnchor:divider.bottomAnchor constant:14],
        [section_title.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:margin],

        [intro.topAnchor constraintEqualToAnchor:section_title.bottomAnchor constant:4],
        [intro.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:margin],
        [intro.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-margin],

        [m_PrepareQuickLook.topAnchor constraintEqualToAnchor:intro.bottomAnchor constant:12],
        [m_PrepareQuickLook.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:margin],
        [prepare_note.topAnchor constraintEqualToAnchor:m_PrepareQuickLook.bottomAnchor constant:3],
        [prepare_note.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:margin + note_indent],
        [prepare_note.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-margin],

        [m_KeptQuickLook.topAnchor constraintEqualToAnchor:prepare_note.bottomAnchor constant:12],
        [kept_label.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:margin],
        [kept_label.firstBaselineAnchor constraintEqualToAnchor:m_KeptQuickLook.firstBaselineAnchor],
        [m_KeptQuickLook.leadingAnchor constraintEqualToAnchor:kept_label.trailingAnchor constant:8],
        [kept_note.topAnchor constraintEqualToAnchor:m_KeptQuickLook.bottomAnchor constant:3],
        [kept_note.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:margin + note_indent],
        [kept_note.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-margin],

        [m_QuickLookLowPower.topAnchor constraintEqualToAnchor:kept_note.bottomAnchor constant:12],
        [m_QuickLookLowPower.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:margin],
        [low_power_note.topAnchor constraintEqualToAnchor:m_QuickLookLowPower.bottomAnchor constant:3],
        [low_power_note.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:margin + note_indent],
        [low_power_note.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-margin],
        [low_power_note.bottomAnchor constraintLessThanOrEqualToAnchor:container.bottomAnchor constant:-16],
    ]];

    self.view = container;

    __weak PreferencesWindowViewerTab *const weak_self = self;
    const auto reload = [weak_self] {
        dispatch_async(dispatch_get_main_queue(), ^{
          [weak_self reloadQuickLookCaching];
        });
    };
    auto &config = GlobalConfig();
    for( const char *const key : {PreparePreviewsKey, KeptPreviewsKey, InLowPowerModeKey} )
        m_QuickLookObservations.push_back(config.Observe(key, reload));
    [self reloadQuickLookCaching];

    NSLayoutConstraint *const width_pin = [container.widthAnchor constraintEqualToConstant:legacy_size.width];
    width_pin.active = true;
    const NSSize fitting = container.fittingSize;
    width_pin.active = false;
    container.frame =
        NSMakeRect(0, 0, legacy_size.width, std::max(legacy_size.height + 245.0, std::ceil(fitting.height)));
    [container layoutSubtreeIfNeeded];
}

- (void)reloadQuickLookCaching
{
    using namespace nc::viewer::ultra;
    const auto &config = GlobalConfig();
    m_PrepareQuickLook.state = config.GetBool(PreparePreviewsKey) ? NSControlStateValueOn : NSControlStateValueOff;
    m_QuickLookLowPower.state = config.GetBool(InLowPowerModeKey) ? NSControlStateValueOn : NSControlStateValueOff;

    const int configured = config.GetInt(KeptPreviewsKey);
    [m_KeptQuickLook removeAllItems];
    [m_KeptQuickLook
        addItemWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Default for this Mac (%d)",
                                                                      "Viewer Quick Look caching: kept previews"),
                                                    DefaultKeptPreviews(NSProcessInfo.processInfo.physicalMemory)]];
    m_KeptQuickLook.lastItem.tag = -1;
    [m_KeptQuickLook.menu addItem:NSMenuItem.separatorItem];
    std::vector<int> choices(g_KeptQuickLookChoices.begin(), g_KeptQuickLookChoices.end());
    if( const int effective = EffectiveKeptPreviews(configured, 0);
        configured >= 0 && std::ranges::find(choices, effective) == choices.end() ) {
        choices.push_back(effective);
        std::ranges::sort(choices);
    }
    for( const int count : choices ) {
        [m_KeptQuickLook addItemWithTitle:QuickLookKeptTitle(count)];
        m_KeptQuickLook.lastItem.tag = count;
    }
    [m_KeptQuickLook selectItemWithTag:configured < 0 ? -1 : EffectiveKeptPreviews(configured, 0)];
}

- (void)prepareQuickLookChanged:(NSButton *)_sender
{
    GlobalConfig().Set(nc::viewer::ultra::PreparePreviewsKey, _sender.state == NSControlStateValueOn);
}

- (void)keptQuickLookChanged:(NSPopUpButton *)_sender
{
    GlobalConfig().Set(nc::viewer::ultra::KeptPreviewsKey, static_cast<int>(_sender.selectedTag));
}

- (void)quickLookLowPowerChanged:(NSButton *)_sender
{
    GlobalConfig().Set(nc::viewer::ultra::InLowPowerModeKey, _sender.state == NSControlStateValueOn);
}

- (NSToolbarItem *)toolbarItem
{
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:self.identifier];
    item.image = self.toolbarItemImage;
    item.label = self.toolbarItemLabel;
    item.enabled = true;
    return item;
}

- (NSString *)identifier
{
    return NSStringFromClass(self.class);
}

- (NSImage *)toolbarItemImage
{
    return [NSImage imageNamed:@"preferences.toolbar.viewer"];
}

- (NSString *)toolbarItemLabel
{
    return NSLocalizedStringFromTable(@"Viewer", @"Preferences", "General preferences tab title");
}

- (void)changeAttributes:(id) [[maybe_unused]] _sender
{
} // wtf, is this necessary?

- (IBAction)DefaultEncodingChanged:(id) [[maybe_unused]] _sender
{
    for( const auto &i : nc::utility::LiteralEncodingsList() )
        if( [(__bridge NSString *)i.second isEqualToString:[[self.DefaultEncoding selectedItem] title]] ) {
            GlobalConfig().Set(g_ConfigDefaultEncoding, nc::utility::NameFromEncoding(i.first));
            break;
        }
}

- (IBAction)ClearHistory:(id) [[maybe_unused]] _sender
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText =
        NSLocalizedStringFromTable(@"Are you sure you want to clear saved file states?",
                                   @"Preferences",
                                   "Message text asking if user really wants to clear saved viewer file states");
    alert.informativeText =
        NSLocalizedStringFromTable(@"This will erase stored positions, encodings, selections, etc.",
                                   @"Preferences",
                                   "Informative text displayed when the user is going to clear saved file state");
    [alert addButtonWithTitle:NSLocalizedString(@"OK", "")];
    [alert addButtonWithTitle:NSLocalizedString(@"Cancel", "")];
    [[alert.buttons objectAtIndex:0] setKeyEquivalent:@""];
    if( [alert runModal] == NSAlertFirstButtonReturn )
        m_History->ClearHistory();
}

@end
