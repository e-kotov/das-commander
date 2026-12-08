// Copyright (C) 2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "PreferencesWindowCompressionTab.h"
#include "SettingsModernUI.h"
#include "../Bootstrap/Config.h"
#include <Operations/Compression.h>
#include <Utility/ObjCpp.h>
#include <VFS/RarHelper.h>

#include <algorithm>

namespace {

const auto g_ConfigFormat = "compression.format";
const auto g_ConfigMethod = "compression.method";
const auto g_ConfigLevel = "compression.level";
const auto g_ConfigRarSupport = "compression.rarSupport";

NSArray<NSDictionary<NSString *, NSString *> *> *FormatItems()
{
    return @[
        @{@"value": @"zip", @"title": @"Zip"},
        @{@"value": @"7z", @"title": @"7z"},
        @{@"value": @"tar", @"title": @"Tar"},
    ];
}

NSArray<NSDictionary<NSString *, NSString *> *> *MethodItemsForFormat(NSString *_format)
{
    if( [_format isEqualToString:@"tar"] )
        return @[
            @{@"value": @"none", @"title": @"None"},
            @{@"value": @"gzip", @"title": @"Gzip"},
            @{@"value": @"bzip2", @"title": @"Bzip2"},
            @{@"value": @"xz", @"title": @"Xz"},
            @{@"value": @"zstd", @"title": @"Zstd"},
        ];

    return @[
        @{@"value": @"store", @"title": @"Store"},
        @{@"value": @"deflate", @"title": @"Deflate"},
        @{@"value": @"bzip2", @"title": @"Bzip2"},
        @{@"value": @"lzma", @"title": @"LZMA"},
        @{@"value": @"zstd", @"title": @"Zstd"},
    ];
}

NSString *DefaultMethodForFormat(NSString *_format)
{
    return [_format isEqualToString:@"tar"] ? @"none" : @"deflate";
}

void AddPopUpItem(NSPopUpButton *_popup, NSString *_title, id _represented_object)
{
    [_popup addItemWithTitle:_title];
    _popup.lastItem.representedObject = _represented_object;
}

NSString *SelectedValue(NSPopUpButton *_popup)
{
    return nc::objc_cast<NSString>(_popup.selectedItem.representedObject);
}

void SelectValue(NSPopUpButton *_popup, id _value)
{
    for( NSMenuItem *item in _popup.itemArray )
        if( [item.representedObject isEqual:_value] ) {
            [_popup selectItem:item];
            return;
        }
}

} // namespace

@interface PreferencesWindowCompressionTab ()
@property(nonatomic) NSPopUpButton *formatPopUp;
@property(nonatomic) NSPopUpButton *methodPopUp;
@property(nonatomic) NSPopUpButton *levelPopUp;
@property(nonatomic) NSSwitch *rarSupportCheckbox;
@property(nonatomic) NSTextField *helperStatusLabel;

- (void)buildViews;
- (void)loadSettings;
- (void)rebuildMethodPopUpForFormat:(NSString *)_format preferredMethod:(NSString *)_preferred_method;
- (void)updateLevelEnabled;
- (void)formatChanged:(id)_sender;
- (void)methodChanged:(id)_sender;
- (void)levelChanged:(id)_sender;
- (void)rarSupportChanged:(id)_sender;
- (void)updateHelperStatus;
@end

@implementation PreferencesWindowCompressionTab
@synthesize formatPopUp;
@synthesize methodPopUp;
@synthesize levelPopUp;
@synthesize rarSupportCheckbox;
@synthesize helperStatusLabel;

- (instancetype)init
{
    return [super init];
}

- (void)loadView
{
    [self buildViews];
    [self loadSettings];
}

- (void)buildViews
{
    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:620.];

    self.formatPopUp = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.methodPopUp = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.levelPopUp = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    for( NSPopUpButton *popup in @[self.formatPopUp, self.methodPopUp, self.levelPopUp] ) {
        popup.translatesAutoresizingMaskIntoConstraints = NO;
        [popup.widthAnchor constraintGreaterThanOrEqualToConstant:190].active = YES;
    }

    for( NSDictionary<NSString *, NSString *> *item in FormatItems() )
        AddPopUpItem(self.formatPopUp, item[@"title"], item[@"value"]);
    for( int level = 1; level <= 9; ++level )
        AddPopUpItem(self.levelPopUp, [NSString stringWithFormat:@"%d", level], @(level));

    self.formatPopUp.target = self;
    self.formatPopUp.action = @selector(formatChanged:);
    self.methodPopUp.target = self;
    self.methodPopUp.action = @selector(methodChanged:);
    self.levelPopUp.target = self;
    self.levelPopUp.action = @selector(levelChanged:);

    NCSettingsCard *const defaults_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    [defaults_card
        addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(
                                               @"Format", @"Preferences", "Compression preferences: format label")
                                  subtitle:nil
                              trailingView:self.formatPopUp]];
    [defaults_card
        addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(
                                               @"Algorithm", @"Preferences", "Compression preferences: algorithm label")
                                  subtitle:nil
                              trailingView:self.methodPopUp]];
    [defaults_card
        addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(
                                               @"Level", @"Preferences", "Compression preferences: level label")
                                  subtitle:nil
                              trailingView:self.levelPopUp]];
    [form addSectionWithTitle:NSLocalizedStringFromTable(
                                  @"Archive Defaults", @"Preferences", "Compression preferences: settings group title")
                         card:defaults_card
                       footer:nil];

    self.rarSupportCheckbox = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.rarSupportCheckbox.controlSize = NSControlSizeSmall;
    self.rarSupportCheckbox.target = self;
    self.rarSupportCheckbox.action = @selector(rarSupportChanged:);

    NCSettingsCard *const rar_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    NCSettingsRow *const rar_row =
        [NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(@"Use the ncrar-helper component for RAR archives",
                                                               @"Preferences",
                                                               "Compression preferences: RAR helper checkbox")
                           subtitle:@" "
                       trailingView:self.rarSupportCheckbox];
    self.helperStatusLabel = rar_row.subtitleLabel;
    self.helperStatusLabel.stringValue = @"";
    self.helperStatusLabel.hidden = true;
    [rar_card addRow:rar_row];
    [form addSectionWithTitle:NSLocalizedStringFromTable(
                                  @"RAR Support", @"Preferences", "Compression preferences: RAR section title")
                         card:rar_card
                       footer:nil];

    [form settingsLayoutForWidth:620. minimumHeight:0.];
    self.view = form;
}

- (void)loadSettings
{
    nc::config::Config &config = GlobalConfig();
    const nc::ops::CompressionOptions options = nc::ops::ResolveCompressionOptions(
        config.GetString(g_ConfigFormat), config.GetString(g_ConfigMethod), config.GetInt(g_ConfigLevel));

    NSString *format = [NSString stringWithUTF8String:nc::ops::CompressionFormatName(options.format)];
    SelectValue(self.formatPopUp, format);
    [self rebuildMethodPopUpForFormat:format
                      preferredMethod:[NSString stringWithUTF8String:nc::ops::CompressionMethodName(options.method)]];
    SelectValue(self.levelPopUp, @(options.level));

    self.rarSupportCheckbox.state = config.GetBool(g_ConfigRarSupport) ? NSControlStateValueOn : NSControlStateValueOff;
    [self updateLevelEnabled];
    [self updateHelperStatus];
}

- (void)rebuildMethodPopUpForFormat:(NSString *)_format preferredMethod:(NSString *)_preferred_method
{
    [self.methodPopUp removeAllItems];
    bool preferred_method_exists = false;
    for( NSDictionary<NSString *, NSString *> *item in MethodItemsForFormat(_format) ) {
        AddPopUpItem(self.methodPopUp, item[@"title"], item[@"value"]);
        if( [item[@"value"] isEqualToString:_preferred_method] )
            preferred_method_exists = true;
    }

    SelectValue(self.methodPopUp, preferred_method_exists ? _preferred_method : DefaultMethodForFormat(_format));
    [self updateLevelEnabled];
}

- (void)updateLevelEnabled
{
    NSString *method = SelectedValue(self.methodPopUp);
    self.levelPopUp.enabled = ![method isEqualToString:@"store"] && ![method isEqualToString:@"none"];
}

- (void)formatChanged:(id) [[maybe_unused]] _sender
{
    NSString *format = SelectedValue(self.formatPopUp);
    if( format == nil )
        return;
    GlobalConfig().Set(g_ConfigFormat, format.UTF8String);

    NSString *previous_method = SelectedValue(self.methodPopUp);
    [self rebuildMethodPopUpForFormat:format preferredMethod:previous_method];
    GlobalConfig().Set(g_ConfigMethod, SelectedValue(self.methodPopUp).UTF8String);
}

- (void)methodChanged:(id) [[maybe_unused]] _sender
{
    GlobalConfig().Set(g_ConfigMethod, SelectedValue(self.methodPopUp).UTF8String);
    [self updateLevelEnabled];
}

- (void)levelChanged:(id) [[maybe_unused]] _sender
{
    GlobalConfig().Set(g_ConfigLevel, [self.levelPopUp.selectedItem.representedObject intValue]);
}

- (void)rarSupportChanged:(id) [[maybe_unused]] _sender
{
    const bool enabled = self.rarSupportCheckbox.state == NSControlStateValueOn;
    GlobalConfig().Set(g_ConfigRarSupport, enabled);
    nc::vfs::rar::SetHelperEnabled(enabled);
    [self updateHelperStatus];
}

- (void)updateHelperStatus
{
    NSString *status = @"";
    if( !nc::vfs::rar::IsHelperEnabled() ) {
        status = NSLocalizedStringFromTable(@"Disabled", @"Preferences", "Compression preferences: RAR helper status");
    }
    else if( const std::optional<std::string> path = nc::vfs::rar::HelperPath(); !path ) {
        status = NSLocalizedStringFromTable(@"Not installed - the built-in RAR reader is used",
                                            @"Preferences",
                                            "Compression preferences: RAR helper status");
    }
    else {
        NSString *const executable = [NSString stringWithUTF8String:path->c_str()];
        NSString *const bundle_path = [[[executable stringByDeletingLastPathComponent]
            stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
        NSString *const version =
            [[NSBundle bundleWithPath:bundle_path] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        if( version.length ) {
            status =
                [NSString stringWithFormat:NSLocalizedStringFromTable(@"Installed · version %@",
                                                                      @"Preferences",
                                                                      "Compression preferences: RAR helper status"),
                                           version];
        }
        else {
            status =
                NSLocalizedStringFromTable(@"Installed", @"Preferences", "Compression preferences: RAR helper status");
        }
    }
    self.helperStatusLabel.stringValue = status;
    self.helperStatusLabel.hidden = (status.length == 0);
    if( NCSettingsFormView *const form = nc::objc_cast<NCSettingsFormView>(self.view) )
        [form relayout];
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
    NSImage *image = [NSImage imageWithSystemSymbolName:@"doc.zipper" accessibilityDescription:nil];
    return image ?: [NSImage imageNamed:NSImageNameAdvanced];
}

- (NSString *)toolbarItemLabel
{
    return NSLocalizedStringFromTable(@"Compression", @"Preferences", "Compression preferences tab title");
}

@end
