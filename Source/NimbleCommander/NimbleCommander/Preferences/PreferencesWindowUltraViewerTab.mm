// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "PreferencesWindowUltraViewerTab.h"
#include "../Bootstrap/Config.h"
#include <Config/Config.h>
#include <Viewer/UltraViewer.h>
#include <algorithm>
#include <array>
#include <vector>

using namespace nc::viewer::ultra;

namespace {

// Choices offered for the number of kept previews, besides the default.
constexpr std::array<int, 6> g_KeptChoices = {0, 5, 10, 20, 30, 50};

NSTextField *SecondaryLabel(NSString *_text)
{
    NSTextField *const label = [NSTextField wrappingLabelWithString:_text];
    label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    label.textColor = NSColor.secondaryLabelColor;
    return label;
}

NSString *KeptTitle(int _count)
{
    if( _count == 0 )
        return NSLocalizedString(@"None", "UltraViewer: keep no previews");
    return [NSString stringWithFormat:@"%d", _count];
}

} // namespace

@implementation PreferencesWindowUltraViewerTab {
    std::vector<nc::config::Token> m_Observations;
    NSButton *m_Prepare;
    NSPopUpButton *m_Kept;
    NSButton *m_LowPower;
}

- (instancetype)init
{
    return [super initWithNibName:nil bundle:nil];
}

- (NSString *)identifier
{
    return NSStringFromClass(self.class);
}

- (NSImage *)toolbarItemImage
{
    return [NSImage imageWithSystemSymbolName:@"bolt.fill" accessibilityDescription:nil];
}

- (NSString *)toolbarItemLabel
{
    return NSLocalizedString(@"UltraViewer", "Settings pane title");
}

- (void)loadView
{
    NSView *const view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 640, 330)];

    NSTextField *const intro = [NSTextField
        wrappingLabelWithString:NSLocalizedString(@"UltraViewer keeps the previews of slow files ready, so the Viewer "
                                                  @"shows them at once: EPUB books, Word, Excel and PowerPoint "
                                                  @"files, and PDFs from 20 MB. Other files preview quickly anyway.",
                                                  "UltraViewer settings introduction")];

    m_Prepare =
        [NSButton checkboxWithTitle:NSLocalizedString(@"Prepare previews in the background", "UltraViewer setting")
                             target:self
                             action:@selector(prepareChanged:)];
    NSTextField *const prepare_note =
        SecondaryLabel(NSLocalizedString(@"When the file cursor rests on such a file and the Viewer would show it as a "
                                         @"preview, the preview starts loading. A book keeps Quick Look busy for "
                                         @"several seconds, so books start loading at most every 10 seconds.",
                                         "UltraViewer setting note"));

    NSTextField *const kept_label =
        [NSTextField labelWithString:NSLocalizedString(@"Keep recent previews ready:", "UltraViewer setting")];
    m_Kept = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:false];
    m_Kept.target = self;
    m_Kept.action = @selector(keptChanged:);
    NSTextField *const kept_note = SecondaryLabel(
        NSLocalizedString(@"A kept book or large document can use 50 to 600 MB of memory. Kept previews are "
                          @"dropped after 5 minutes unused, when their file changes or its disk is ejected, and "
                          @"all at once when the Mac runs short of memory.",
                          "UltraViewer setting note"));

    m_LowPower = [NSButton checkboxWithTitle:NSLocalizedString(@"Also in Low Power Mode", "UltraViewer setting")
                                      target:self
                                      action:@selector(lowPowerChanged:)];
    NSTextField *const low_power_note = SecondaryLabel(NSLocalizedString(
        @"Otherwise nothing is prepared or kept while Low Power Mode is on.", "UltraViewer setting note"));

    for( NSView *const subview :
         @[intro, m_Prepare, prepare_note, kept_label, m_Kept, kept_note, m_LowPower, low_power_note] ) {
        subview.translatesAutoresizingMaskIntoConstraints = false;
        [view addSubview:subview];
    }
    // Notes line up with the text of their checkbox or pop-up.
    constexpr CGFloat note_indent = 20;
    [NSLayoutConstraint activateConstraints:@[
        [intro.topAnchor constraintEqualToAnchor:view.topAnchor constant:16],
        [intro.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
        [intro.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-20],

        [m_Prepare.topAnchor constraintEqualToAnchor:intro.bottomAnchor constant:16],
        [m_Prepare.leadingAnchor constraintEqualToAnchor:intro.leadingAnchor],
        [prepare_note.topAnchor constraintEqualToAnchor:m_Prepare.bottomAnchor constant:4],
        [prepare_note.leadingAnchor constraintEqualToAnchor:intro.leadingAnchor constant:note_indent],
        [prepare_note.trailingAnchor constraintEqualToAnchor:intro.trailingAnchor],

        [m_Kept.topAnchor constraintEqualToAnchor:prepare_note.bottomAnchor constant:14],
        [kept_label.leadingAnchor constraintEqualToAnchor:intro.leadingAnchor],
        [kept_label.firstBaselineAnchor constraintEqualToAnchor:m_Kept.firstBaselineAnchor],
        [m_Kept.leadingAnchor constraintEqualToAnchor:kept_label.trailingAnchor constant:8],
        [kept_note.topAnchor constraintEqualToAnchor:m_Kept.bottomAnchor constant:4],
        [kept_note.leadingAnchor constraintEqualToAnchor:intro.leadingAnchor constant:note_indent],
        [kept_note.trailingAnchor constraintEqualToAnchor:intro.trailingAnchor],

        [m_LowPower.topAnchor constraintEqualToAnchor:kept_note.bottomAnchor constant:14],
        [m_LowPower.leadingAnchor constraintEqualToAnchor:intro.leadingAnchor],
        [low_power_note.topAnchor constraintEqualToAnchor:m_LowPower.bottomAnchor constant:4],
        [low_power_note.leadingAnchor constraintEqualToAnchor:intro.leadingAnchor constant:note_indent],
        [low_power_note.trailingAnchor constraintEqualToAnchor:intro.trailingAnchor],
        [low_power_note.bottomAnchor constraintLessThanOrEqualToAnchor:view.bottomAnchor constant:-16],
    ]];
    self.view = view;

    __weak PreferencesWindowUltraViewerTab *const weak_self = self;
    const auto reload = [weak_self] {
        dispatch_async(dispatch_get_main_queue(), ^{
          [weak_self reload];
        });
    };
    auto &config = GlobalConfig();
    for( const char *const key : {PreparePreviewsKey, KeptPreviewsKey, InLowPowerModeKey} )
        m_Observations.push_back(config.Observe(key, reload));
    [self reload];
}

- (void)reload
{
    const auto &config = GlobalConfig();
    m_Prepare.state = config.GetBool(PreparePreviewsKey) ? NSControlStateValueOn : NSControlStateValueOff;
    m_LowPower.state = config.GetBool(InLowPowerModeKey) ? NSControlStateValueOn : NSControlStateValueOff;

    const int configured = config.GetInt(KeptPreviewsKey);
    [m_Kept removeAllItems];
    [m_Kept addItemWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Default for this Mac (%d)",
                                                                          "UltraViewer: kept previews by memory"),
                                                        DefaultKeptPreviews(NSProcessInfo.processInfo.physicalMemory)]];
    m_Kept.lastItem.tag = -1;
    [m_Kept.menu addItem:NSMenuItem.separatorItem];
    std::vector<int> choices(g_KeptChoices.begin(), g_KeptChoices.end());
    // A number set in the settings file stays visible.
    if( const int effective = EffectiveKeptPreviews(configured, 0);
        configured >= 0 && std::ranges::find(choices, effective) == choices.end() ) {
        choices.push_back(effective);
        std::ranges::sort(choices);
    }
    for( const int count : choices ) {
        [m_Kept addItemWithTitle:KeptTitle(count)];
        m_Kept.lastItem.tag = count;
    }
    [m_Kept selectItemWithTag:configured < 0 ? -1 : EffectiveKeptPreviews(configured, 0)];
}

- (void)prepareChanged:(NSButton *)_sender
{
    GlobalConfig().Set(PreparePreviewsKey, _sender.state == NSControlStateValueOn);
}

- (void)keptChanged:(NSPopUpButton *)_sender
{
    GlobalConfig().Set(KeptPreviewsKey, static_cast<int>(_sender.selectedTag));
}

- (void)lowPowerChanged:(NSButton *)_sender
{
    GlobalConfig().Set(InLowPowerModeKey, _sender.state == NSControlStateValueOn);
}

@end
