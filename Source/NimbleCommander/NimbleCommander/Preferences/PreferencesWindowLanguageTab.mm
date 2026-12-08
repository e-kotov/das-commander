// Copyright (C) 2026 cfanmaoli. Subject to GNU General Public License version 3.
#include "PreferencesWindowLanguageTab.h"
#include "SettingsModernUI.h"
#include "../Core/LanguagePack.h"
#include <Utility/ObjCpp.h>

#include <cstdint>
#include <limits>
#include <string>
#include <vector>

using namespace std::literals;

static NSString *FromStd(const std::string &_string)
{
    return [NSString stringWithUTF8String:_string.c_str()];
}

namespace {

enum class EntryKind : std::uint8_t {
    FollowSystem,
    BuiltIn,
    Pack,
};

struct Entry {
    EntryKind kind;
    std::string value;
};

} // namespace

@implementation PreferencesWindowLanguageTab {
    NSPopUpButton *m_LanguagePopup;
    NSButton *m_RestartButton;
    NSPopUpButton *m_PackPopup;
    NSTextField *m_PackValue;
    NSTextField *m_Status;
    NSButton *m_RemoveButton;
    std::vector<Entry> m_Entries;
    std::vector<nc::lang::PackInfo> m_Packs;
}

- (void)loadView
{
    NCSettingsFormView *const form = [[NCSettingsFormView alloc] initWithInitialWidth:620.];

    m_LanguagePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:false];
    m_LanguagePopup.target = self;
    m_LanguagePopup.action = @selector(onLanguageChanged:);
    [m_LanguagePopup.widthAnchor constraintGreaterThanOrEqualToConstant:150.].active = true;
    [m_LanguagePopup.widthAnchor constraintLessThanOrEqualToConstant:190.].active = true;

    m_RestartButton =
        [NSButton buttonWithTitle:NSLocalizedStringFromTable(
                                      @"Restart to Apply", @"Preferences", "Language preferences tab button")
                           target:self
                           action:@selector(onRestart:)];

    NCSettingsCard *const lang_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    [lang_card
        addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(
                                               @"Interface language", @"Preferences", "Language preferences tab label")
                                  subtitle:NSLocalizedStringFromTable(
                                               @"A restart is required for a language change to take effect.",
                                               @"Preferences",
                                               "Language preferences tab hint")
                              trailingView:NCSettingsTrailingCluster(@[m_LanguagePopup, m_RestartButton], 8.)]];
    [form
        addSectionWithTitle:NSLocalizedStringFromTable(@"Interface Language", @"Preferences", "Language section title")
                       card:lang_card
                     footer:nil];

    m_PackPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:false];
    m_PackPopup.target = self;
    m_PackPopup.action = @selector(onPackSelectionChanged:);
    [m_PackPopup.widthAnchor constraintGreaterThanOrEqualToConstant:150.].active = true;
    [m_PackPopup.widthAnchor constraintLessThanOrEqualToConstant:190.].active = true;

    m_RemoveButton = [NSButton
        buttonWithTitle:NSLocalizedStringFromTable(@"Remove", @"Preferences", "Language preferences tab button")
                 target:self
                 action:@selector(onRemove:)];

    NSButton *const export_button =
        [NSButton buttonWithTitle:NSLocalizedStringFromTable(
                                      @"Export Current Language…", @"Preferences", "Language preferences tab button")
                           target:self
                           action:@selector(onExport:)];
    NSButton *const import_button =
        [NSButton buttonWithTitle:NSLocalizedStringFromTable(
                                      @"Import Language File…", @"Preferences", "Language preferences tab button")
                           target:self
                           action:@selector(onImport:)];

    NCSettingsCard *const packs_card = [[NCSettingsCard alloc] initWithFrame:NSZeroRect];
    NCSettingsRow *const pack_row = [NCSettingsRow
        rowWithTitle:NSLocalizedStringFromTable(@"Language pack", @"Preferences", "Language preferences tab label")
            subtitle:@" "
        trailingView:NCSettingsTrailingCluster(@[m_PackPopup, m_RemoveButton], 8.)];
    m_PackValue = pack_row.subtitleLabel;
    m_PackValue.stringValue = @"";
    m_PackValue.hidden = true;
    [packs_card addRow:pack_row];
    [packs_card addRow:[NCSettingsRow rowWithTitle:NSLocalizedStringFromTable(@"Export current language",
                                                                              @"Preferences",
                                                                              "Language preferences export label")
                                          subtitle:NSLocalizedStringFromTable(
                                                       @"Save the current localization as JSON to edit translations.",
                                                       @"Preferences",
                                                       "Language preferences export description")
                                      trailingView:export_button]];
    [packs_card
        addRow:[NCSettingsRow
                   rowWithTitle:NSLocalizedStringFromTable(
                                    @"Import language file", @"Preferences", "Language preferences import label")
                       subtitle:NSLocalizedStringFromTable(@"Install a translated JSON file as a custom language pack.",
                                                           @"Preferences",
                                                           "Language preferences import description")
                   trailingView:import_button]];
    [form addSectionWithTitle:NSLocalizedStringFromTable(
                                  @"Language Packs", @"Preferences", "Language preferences tab title")
                         card:packs_card
                       footer:nil];

    m_Status = [NCSettingsCaptionLabel captionWithText:@""];
    m_Status.hidden = true;
    [form addFullWidthView:m_Status topSpacing:10.];

    [form settingsLayoutForWidth:620. minimumHeight:0.];
    self.view = form;
    [self refresh];
}

- (NSString *)titleForLanguage:(const std::string &)_code
{
    return [NSString stringWithFormat:@"%@ (%@)", FromStd(nc::lang::DisplayNameForLanguage(_code)), FromStd(_code)];
}

- (void)refresh
{
    // menu indices include the separators, so every real item carries its index into m_Entries
    m_Entries.clear();
    [m_LanguagePopup removeAllItems];

    auto add_entry = [&](EntryKind _kind, const std::string &_value, NSString *_title) -> NSInteger {
        const NSInteger menu_index = m_LanguagePopup.numberOfItems;
        [m_LanguagePopup addItemWithTitle:_title];
        m_LanguagePopup.lastItem.tag = static_cast<NSInteger>(m_Entries.size());
        m_Entries.push_back({.kind = _kind, .value = _value});
        return menu_index;
    };

    const std::string selection = nc::lang::ActiveLanguageSelection();
    const std::string active_pack = nc::lang::ActivePackIdentifier();
    std::string active_builtin;
    if( selection.starts_with("builtin:") )
        active_builtin = selection.substr(8);

    NSInteger selected_index =
        add_entry(EntryKind::FollowSystem,
                  {},
                  NSLocalizedStringFromTable(@"Follow System", @"Preferences", "Language preferences tab popup"));
    if( !selection.empty() )
        selected_index = -1;

    [m_LanguagePopup.menu addItem:NSMenuItem.separatorItem];
    for( const std::string &code : nc::lang::BuiltInLanguages() ) {
        const NSInteger index = add_entry(EntryKind::BuiltIn, code, [self titleForLanguage:code]);
        if( !active_builtin.empty() && code == active_builtin )
            selected_index = index;
    }

    const std::vector<nc::lang::PackInfo> packs = nc::lang::ListPacks();
    if( !packs.empty() ) {
        [m_LanguagePopup.menu addItem:NSMenuItem.separatorItem];
        for( const nc::lang::PackInfo &pack : packs ) {
            const NSInteger index =
                add_entry(EntryKind::Pack, pack.identifier, [self titleForLanguage:pack.identifier]);
            if( pack.identifier == active_pack )
                selected_index = index;
        }
    }
    [m_LanguagePopup selectItemAtIndex:selected_index < 0 ? 0 : selected_index];

    // The second popup picks *which* installed pack the Remove button applies to, so that a
    // pack can be deleted without activating it first.
    m_Packs = nc::lang::ListPacks();
    [m_PackPopup removeAllItems];
    NSInteger pack_selection = -1;
    for( std::size_t i = 0; i != m_Packs.size(); ++i ) {
        [m_PackPopup addItemWithTitle:[self titleForLanguage:m_Packs[i].identifier]];
        if( m_Packs[i].identifier == active_pack )
            pack_selection = static_cast<NSInteger>(i);
    }
    if( m_Packs.empty() ) {
        [m_PackPopup
            addItemWithTitle:NSLocalizedStringFromTable(@"None", @"Preferences", "Language preferences tab status")];
        [m_PackPopup selectItemAtIndex:0];
        m_PackPopup.enabled = NO;
        m_RemoveButton.enabled = NO;
        m_PackValue.stringValue = @"";
        m_PackValue.hidden = true;
        if( NCSettingsFormView *const form = nc::objc_cast<NCSettingsFormView>(self.view) )
            [form relayout];
    }
    else {
        m_PackPopup.enabled = YES;
        m_RemoveButton.enabled = YES;
        [m_PackPopup selectItemAtIndex:pack_selection < 0 ? 0 : pack_selection];
        [self updatePackInfo];
    }
}

- (void)updatePackInfo
{
    const NSInteger index = m_PackPopup.indexOfSelectedItem;
    if( index < 0 || index >= static_cast<NSInteger>(m_Packs.size()) ) {
        m_PackValue.stringValue = @"";
        m_PackValue.hidden = true;
        if( NCSettingsFormView *const form = nc::objc_cast<NCSettingsFormView>(self.view) )
            [form relayout];
        return;
    }
    const nc::lang::PackInfo &pack = m_Packs[static_cast<std::size_t>(index)];
    const bool active = pack.identifier == nc::lang::ActivePackIdentifier();
    NSString *info = nil;
    if( pack.translated == std::numeric_limits<std::size_t>::max() ) {
        info = [NSString stringWithFormat:NSLocalizedStringFromTable(@"%@ (%@) · language pack · %@ entries",
                                                                     @"Preferences",
                                                                     "Language preferences tab status"),
                                          FromStd(pack.display_name),
                                          FromStd(pack.language),
                                          @(pack.entries)];
    }
    else {
        info = [NSString
            stringWithFormat:NSLocalizedStringFromTable(@"%@ (%@) · language pack · %@ entries · %@ translated",
                                                        @"Preferences",
                                                        "Language preferences tab status"),
                             FromStd(pack.display_name),
                             FromStd(pack.language),
                             @(pack.entries),
                             @(pack.translated)];
    }
    if( active )
        info = [info stringByAppendingFormat:@" · %@",
                                             NSLocalizedStringFromTable(
                                                 @"in use", @"Preferences", "Language preferences tab status")];
    m_PackValue.stringValue = info;
    m_PackValue.hidden = (info.length == 0);
    if( NCSettingsFormView *const form = nc::objc_cast<NCSettingsFormView>(self.view) )
        [form relayout];
}

- (void)setStatus:(NSString *)_status
{
    NSString *const text = _status ?: @"";
    m_Status.stringValue = text;
    m_Status.hidden = (text.length == 0);
    if( NCSettingsFormView *const form = nc::objc_cast<NCSettingsFormView>(self.view) )
        [form relayout];
}

- (void)offerRestart
{
    NSAlert *const alert = [[NSAlert alloc] init];
    alert.messageText =
        NSLocalizedStringFromTable(@"Restart Required", @"Preferences", "Language preferences tab restart prompt");
    alert.informativeText =
        NSLocalizedStringFromTable(@"The interface language will change the next time Das Commander starts.",
                                   @"Preferences",
                                   "Language preferences tab restart prompt");
    [alert addButtonWithTitle:NSLocalizedStringFromTable(
                                  @"Restart Now", @"Preferences", "Language preferences tab button")];
    [alert addButtonWithTitle:NSLocalizedStringFromTable(@"Later", @"Preferences", "Language preferences tab button")];
    if( [alert runModal] == NSAlertFirstButtonReturn )
        nc::lang::RelaunchApplication();
}

- (NSString *)identifier
{
    return NSStringFromClass(self.class);
}

- (NSImage *)toolbarItemImage
{
    // deliberately an asset, not an SF Symbol: rasterising a vector glyph while the window is
    // being laid out during termination trips an assertion inside CoreUI
    return [NSImage imageNamed:@"preferences.toolbar.language"];
}

- (NSString *)toolbarItemLabel
{
    return NSLocalizedStringFromTable(@"Language", @"Preferences", "Language preferences tab title");
}

- (void)onLanguageChanged:(id) [[maybe_unused]] _sender
{
    const NSInteger tag = m_LanguagePopup.selectedItem.tag;
    if( tag < 0 || tag >= static_cast<NSInteger>(m_Entries.size()) )
        return;
    const Entry &entry = m_Entries[static_cast<std::size_t>(tag)];
    switch( entry.kind ) {
        case EntryKind::FollowSystem:
            nc::lang::SetActiveLanguageSelection({});
            break;
        case EntryKind::BuiltIn:
            nc::lang::SetActiveLanguageSelection("builtin:" + entry.value);
            break;
        case EntryKind::Pack:
            nc::lang::SetActiveLanguageSelection("pack:" + entry.value);
            break;
    }
    // Rebuilding the popup while its own action is still being dispatched leaves AppKit looking
    // at a menu that is being torn down - do it on the next runloop turn. No modal here: the
    // "Restart to Apply" button next to the popup is the deliberate way to apply the change.
    dispatch_async(dispatch_get_main_queue(), ^{
      [self refresh];
      [self setStatus:NSLocalizedStringFromTable(@"A restart is required for a language change to take effect.",
                                                 @"Preferences",
                                                 "Language preferences tab hint")];
    });
}

- (void)onRestart:(id) [[maybe_unused]] _sender
{
    // the button is the deliberate way to apply a change, so ask once before dropping whatever
    // the user is doing in the other windows
    NSAlert *const alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedStringFromTable(@"Restart Das Commander to apply the new language?",
                                                   @"Preferences",
                                                   "Language preferences tab restart confirmation");
    alert.informativeText =
        NSLocalizedStringFromTable(@"The interface language will change the next time Das Commander starts.",
                                   @"Preferences",
                                   "Language preferences tab restart prompt");
    [alert addButtonWithTitle:NSLocalizedStringFromTable(
                                  @"Restart Now", @"Preferences", "Language preferences tab button")];
    [alert addButtonWithTitle:NSLocalizedStringFromTable(@"Cancel", @"Preferences", "Language preferences tab button")];
    if( [alert runModal] == NSAlertFirstButtonReturn )
        nc::lang::RelaunchApplication();
}

- (void)onExport:(id) [[maybe_unused]] _sender
{
    const std::string language = nc::lang::CurrentLanguage();
    NSSavePanel *const panel = [NSSavePanel savePanel];
    panel.title = NSLocalizedStringFromTable(
        @"Export Current Language", @"Preferences", "Language preferences tab save panel title");
    panel.nameFieldStringValue = [NSString stringWithFormat:@"%s.json", language.c_str()];
    if( [panel runModal] != NSModalResponseOK )
        return;

    std::string error;
    std::size_t exported_entries = 0;
    if( nc::lang::ExportCurrentLanguage(panel.URL.fileSystemRepresentation, error, &exported_entries) ) {
        NSAlert *const alert = [[NSAlert alloc] init];
        alert.messageText =
            NSLocalizedStringFromTable(@"Export Complete", @"Preferences", "Language preferences tab export result");
        alert.informativeText =
            [NSString stringWithFormat:NSLocalizedStringFromTable(@"Exported %@ entries to:\n%@",
                                                                  @"Preferences",
                                                                  "Language preferences tab export result"),
                                       @(exported_entries),
                                       panel.URL.path];
        [alert addButtonWithTitle:NSLocalizedStringFromTable(@"OK", @"Preferences", "Language preferences tab button")];
        [alert runModal];
        [self setStatus:panel.URL.path];
    }
    else {
        [self reportError:FromStd(error)];
    }
}

- (void)onImport:(id) [[maybe_unused]] _sender
{
    NSOpenPanel *const panel = [NSOpenPanel openPanel];
    panel.title = NSLocalizedStringFromTable(
        @"Import Language File", @"Preferences", "Language preferences tab open panel title");
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    if( [panel runModal] != NSModalResponseOK )
        return;

    nc::lang::ImportStats stats;
    std::string error;
    if( !nc::lang::ImportPack(panel.URL.fileSystemRepresentation, stats, error) ) {
        [self reportError:FromStd(error)];
        return;
    }

    NSMutableString *const message = [NSMutableString string];
    [message appendFormat:NSLocalizedStringFromTable(
                              @"Imported %@ entries for “%@”.\n\nRestart Das Commander to see the new language.",
                              @"Preferences",
                              "Language preferences tab import result"),
                          @(stats.imported),
                          FromStd(stats.display_name)];
    if( stats.skipped_empty )
        [message appendFormat:@"\n\n%@",
                              [NSString stringWithFormat:NSLocalizedStringFromTable(
                                                             @"Skipped %@ entries without a translation.",
                                                             @"Preferences",
                                                             "Language preferences tab import result"),
                                                         @(stats.skipped_empty)]];
    if( stats.skipped_placeholders )
        [message appendFormat:@"\n\n%@",
                              [NSString stringWithFormat:NSLocalizedStringFromTable(
                                                             @"Skipped %@ entries whose format specifiers (%%, %%@, "
                                                             @"%%d …) don’t match the original text.",
                                                             @"Preferences",
                                                             "Language preferences tab import result"),
                                                         @(stats.skipped_placeholders)]];
    if( stats.skipped_malformed )
        [message appendFormat:@"\n\n%@",
                              [NSString
                                  stringWithFormat:NSLocalizedStringFromTable(@"Skipped %@ malformed entries.",
                                                                              @"Preferences",
                                                                              "Language preferences tab import result"),
                                                   @(stats.skipped_malformed)]];
    if( stats.skipped_unknown )
        [message
            appendFormat:@"\n\n%@",
                         [NSString
                             stringWithFormat:NSLocalizedStringFromTable(
                                                  @"Skipped %@ entries that aren’t part of this app’s localization.",
                                                  @"Preferences",
                                                  "Language preferences tab import result"),
                                              @(stats.skipped_unknown)]];
    if( stats.measured_untranslated && stats.identical_to_current )
        [message appendFormat:@"\n\n%@",
                              [NSString stringWithFormat:NSLocalizedStringFromTable(
                                                             @"%@ of them are identical to the text of the current "
                                                             @"language and probably aren’t translated yet.",
                                                             @"Preferences",
                                                             "Language preferences tab import result"),
                                                         @(stats.identical_to_current)]];

    NSAlert *const alert = [[NSAlert alloc] init];
    alert.messageText =
        NSLocalizedStringFromTable(@"Import Complete", @"Preferences", "Language preferences tab import result");
    alert.informativeText = message;
    [alert addButtonWithTitle:NSLocalizedStringFromTable(
                                  @"Restart Now", @"Preferences", "Language preferences tab button")];
    [alert addButtonWithTitle:NSLocalizedStringFromTable(@"Later", @"Preferences", "Language preferences tab button")];
    const BOOL restart = [alert runModal] == NSAlertFirstButtonReturn;

    [self refresh];
    [self setStatus:message];

    if( restart )
        nc::lang::RelaunchApplication();
}

- (void)onPackSelectionChanged:(id) [[maybe_unused]] _sender
{
    [self updatePackInfo];
}

- (void)onRemove:(id) [[maybe_unused]] _sender
{
    const NSInteger index = m_PackPopup.indexOfSelectedItem;
    if( index < 0 || index >= static_cast<NSInteger>(m_Packs.size()) )
        return;
    const nc::lang::PackInfo pack = m_Packs[static_cast<std::size_t>(index)];
    const std::string identifier = pack.identifier;
    if( identifier.empty() )
        return;
    const bool was_active = identifier == nc::lang::ActivePackIdentifier();

    NSAlert *const alert = [[NSAlert alloc] init];
    alert.messageText = [NSString
        stringWithFormat:NSLocalizedStringFromTable(@"Are you sure you want to remove the language pack “%@”?",
                                                    @"Preferences",
                                                    "Language preferences tab confirmation"),
                         FromStd(pack.display_name)];
    alert.informativeText =
        NSLocalizedStringFromTable(@"This can’t be undone.", @"Preferences", "Language preferences tab confirmation");
    [alert addButtonWithTitle:NSLocalizedStringFromTable(@"Remove", @"Preferences", "Language preferences tab button")];
    [alert addButtonWithTitle:NSLocalizedStringFromTable(@"Cancel", @"Preferences", "Language preferences tab button")];
    if( [alert runModal] != NSAlertFirstButtonReturn )
        return;

    std::string error;
    if( !nc::lang::RemovePack(identifier, error) ) {
        [self reportError:FromStd(error)];
        return;
    }
    [self refresh];
    // only the pack that was actually in use needs a restart to disappear from the UI
    [self setStatus:was_active
                        ? NSLocalizedStringFromTable(@"A restart is required for a language change to take effect.",
                                                     @"Preferences",
                                                     "Language preferences tab hint")
                        : [NSString stringWithFormat:NSLocalizedStringFromTable(@"Removed the language pack “%@”.",
                                                                                @"Preferences",
                                                                                "Language preferences tab status"),
                                                     FromStd(pack.display_name)]];
}

- (void)reportError:(NSString *)_detail
{
    NSAlert *const alert = [[NSAlert alloc] init];
    alert.messageText =
        NSLocalizedStringFromTable(@"Unable to use this file", @"Preferences", "Language preferences tab error");
    alert.informativeText = _detail ?: @"";
    [alert addButtonWithTitle:NSLocalizedStringFromTable(@"OK", @"Preferences", "Language preferences tab button")];
    [alert runModal];
}

@end
