// Copyright (C) 2013-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include "PreferencesWindowViewerTab.h"
#include "SettingsModernPanes.h"
#include <Config/Config.h>
#include <Utility/FontExtras.h>
#include <Viewer/History.h>
#include <Viewer/PreviewTiming.h>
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
    NSSwitch *m_PrepareQuickLook;
    NSPopUpButton *m_KeptQuickLook;
    NSSwitch *m_QuickLookLowPower;
    NSSwitch *m_LowPriorityLoading;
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

    m_PrepareQuickLook = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    m_PrepareQuickLook.controlSize = NSControlSizeSmall;
    m_PrepareQuickLook.target = self;
    m_PrepareQuickLook.action = @selector(prepareQuickLookChanged:);

    m_KeptQuickLook = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:false];
    m_KeptQuickLook.target = self;
    m_KeptQuickLook.action = @selector(keptQuickLookChanged:);

    m_QuickLookLowPower = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    m_QuickLookLowPower.controlSize = NSControlSizeSmall;
    m_QuickLookLowPower.target = self;
    m_QuickLookLowPower.action = @selector(quickLookLowPowerChanged:);

    m_LowPriorityLoading = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    m_LowPriorityLoading.controlSize = NSControlSizeSmall;
    m_LowPriorityLoading.target = self;
    m_LowPriorityLoading.action = @selector(lowPriorityLoadingChanged:);

    __weak PreferencesWindowViewerTab *const weak_self = self;
    const auto reload = [weak_self] {
        dispatch_async(dispatch_get_main_queue(), ^{
          [weak_self reloadQuickLookCaching];
        });
    };
    auto &config = GlobalConfig();
    for( const char *const key :
         {PreparePreviewsKey, KeptPreviewsKey, InLowPowerModeKey, nc::viewer::LowPriorityLoadingKey} )
        m_QuickLookObservations.push_back(config.Observe(key, reload));
    [self reloadQuickLookCaching];

    self.view = NCModernizeViewerPaneView(self.view,
                                          self.DefaultEncoding,
                                          m_PrepareQuickLook,
                                          m_KeptQuickLook,
                                          m_QuickLookLowPower,
                                          m_LowPriorityLoading);
}

- (void)reloadQuickLookCaching
{
    using namespace nc::viewer::ultra;
    const auto &config = GlobalConfig();
    m_PrepareQuickLook.state = config.GetBool(PreparePreviewsKey) ? NSControlStateValueOn : NSControlStateValueOff;
    m_QuickLookLowPower.state = config.GetBool(InLowPowerModeKey) ? NSControlStateValueOn : NSControlStateValueOff;
    m_LowPriorityLoading.state =
        config.GetBool(nc::viewer::LowPriorityLoadingKey) ? NSControlStateValueOn : NSControlStateValueOff;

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

- (void)prepareQuickLookChanged:(NSSwitch *)_sender
{
    GlobalConfig().Set(nc::viewer::ultra::PreparePreviewsKey, _sender.state == NSControlStateValueOn);
}

- (void)keptQuickLookChanged:(NSPopUpButton *)_sender
{
    GlobalConfig().Set(nc::viewer::ultra::KeptPreviewsKey, static_cast<int>(_sender.selectedTag));
}

- (void)quickLookLowPowerChanged:(NSSwitch *)_sender
{
    GlobalConfig().Set(nc::viewer::ultra::InLowPowerModeKey, _sender.state == NSControlStateValueOn);
}

- (void)lowPriorityLoadingChanged:(NSSwitch *)_sender
{
    GlobalConfig().Set(nc::viewer::LowPriorityLoadingKey, _sender.state == NSControlStateValueOn);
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
