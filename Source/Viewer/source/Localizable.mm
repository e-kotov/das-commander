// Copyright (C) 2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include <Viewer/Localizable.h>
#include "Internal.h"

// NB! Do NOT include this file into the unity build lest it break Xcode's automatic extraction of localizable strings.

namespace nc::viewer::localizable {

NSString *FooterSyntaxPlainText()
{
    return NSLocalizedString(@"Plain Text", "Menu element of language selection");
}

NSString *FooterModeTextTitle()
{
    return NSLocalizedString(@"Text", "Tooltip for menu element");
}

NSString *FooterModeHexTitle()
{
    return NSLocalizedString(@"Hex", "Tooltip for menu element");
}

NSString *FooterModePreviewTitle()
{
    return NSLocalizedString(@"Quick Look", "Tooltip for menu element");
}

NSString *FooterModeTableTitle()
{
    return NSLocalizedString(@"Table", "Tooltip for menu element");
}

NSString *FooterModeArchiveTitle()
{
    return NSLocalizedString(@"Archive", "Menu item title for archive contents viewer mode");
}

NSString *FooterModeTooltip()
{
    return NSLocalizedString(@"View mode", "Tooltip for the footer element");
}

NSString *FooterEncodingTooltip()
{
    return NSLocalizedString(@"File encoding", "Tooltip for the footer element");
}

NSString *FooterLanguageHighlightingTooltip()
{
    return NSLocalizedString(@"Language highlighting", "Tooltip for the footer element");
}

NSString *FooterWrapLinesTooltip()
{
    return NSLocalizedString(@"Wrap lines", "Tooltip for the footer element");
}

NSString *FooterFileSizeTooltip()
{
    return NSLocalizedString(@"File size", "Tooltip for the footer element");
}

NSString *FooterFilePositionTooltip()
{
    return NSLocalizedString(@"File position", "Tooltip for the footer element");
}

NSString *ViewControllerSearchInFilePlaceholder()
{
    return NSLocalizedString(@"Search in file", "Placeholder for search text field in internal viewer");
}

NSString *ViewControllerSearchInArchivePlaceholder()
{
    return NSLocalizedString(@"Filter archive entries",
                             "Placeholder for search text field in internal viewer archive mode");
}

NSString *ViewControllerSearchNotFoundStatus()
{
    return NSLocalizedString(@"Not found", "Status label when internal viewer search or filter has no matches");
}

NSString *ViewControllerCaseSensitiveSearchMenuTitle()
{
    return NSLocalizedString(@"Case-sensitive search", "Menu item option in internal viewer search");
}

NSString *ViewControllerFindWholePhraseMenuTitle()
{
    return NSLocalizedString(@"Find whole phrase", "Menu item option in internal viewer search");
}

NSString *ViewControllerClearRecentsMenuTitle()
{
    return NSLocalizedString(@"Clear Recents", "Menu item title in internal viewer search");
}

NSString *ViewControllerRecentSearchesMenuTitle()
{
    return NSLocalizedString(@"Recent Searches", "Menu item title in internal viewer search");
}

NSString *ViewControllerRecentsMenuTitle()
{
    return NSLocalizedString(@"Recents", "Menu item title in internal viewer search");
}

NSString *ViewControllerTitleFormat()
{
    return NSLocalizedString(@"File View - %@", "Window title for internal file viewer");
}

NSString *ViewControllerOpeningFileTitle()
{
    return NSLocalizedString(@"Opening file...", "Title for process sheet when opening a vfs file");
}

NSString *HexRulerOffsetTitle()
{
    return NSLocalizedString(@"Offset", "Column ruler title for byte offset column in hex viewer");
}

NSString *HexRulerDecodedTitle()
{
    return NSLocalizedString(@"Decoded", "Column ruler title for decoded text column in hex viewer");
}

NSString *HexFooterAutoTitle()
{
    return NSLocalizedString(@"Auto", "Automatic bytes-per-row option in hex viewer");
}

NSString *HexFooterBytesPerRowTooltip()
{
    return NSLocalizedString(@"Bytes per row", "Tooltip for hex viewer bytes-per-row selector");
}

NSString *HexFooterInspectorTooltip()
{
    return NSLocalizedString(@"Toggle Data Inspector", "Tooltip for hex viewer data inspector toggle button");
}

NSString *HexInspectorHideTooltip()
{
    return NSLocalizedString(@"Hide Data Inspector", "Tooltip for hex viewer data inspector collapse button");
}

NSString *HexInspectorEndianTooltip()
{
    return NSLocalizedString(@"Byte order (Little-Endian / Big-Endian)",
                             "Tooltip for hex viewer data inspector endianness toggle");
}

NSString *HexMenuCopyHexTitle()
{
    return NSLocalizedString(@"Copy as Hex", "Hex viewer context menu item");
}

NSString *HexMenuCopyCompactHexTitle()
{
    return NSLocalizedString(@"Copy as Compact Hex", "Hex viewer context menu item");
}

NSString *HexMenuCopyTextTitle()
{
    return NSLocalizedString(@"Copy as Text", "Hex viewer context menu item");
}

NSString *HexMenuCopyCArrayTitle()
{
    return NSLocalizedString(@"Copy as C Byte Array", "Hex viewer context menu item");
}

NSString *HexMenuCopyOffsetTitle()
{
    return NSLocalizedString(@"Copy Offset", "Hex viewer context menu item");
}

NSString *HexMenuSelectionNotLoadedTitle()
{
    return NSLocalizedString(@"Cannot copy: the entire selection is not loaded", "Hex viewer copy restriction");
}

NSString *HexMenuCopyClickedByteTitle()
{
    return NSLocalizedString(@"Copy Clicked Byte", "Hex viewer context menu submenu title");
}

NSString *HexMenuBytesPerRowTitle()
{
    return NSLocalizedString(@"Bytes per Row", "Hex viewer context menu submenu title");
}

NSString *HexMenuBytes8Title()
{
    return NSLocalizedString(@"8 Bytes", "Hex viewer context menu item");
}

NSString *HexMenuBytes16Title()
{
    return NSLocalizedString(@"16 Bytes", "Hex viewer context menu item");
}

NSString *HexMenuBytes32Title()
{
    return NSLocalizedString(@"32 Bytes", "Hex viewer context menu item");
}

NSString *HexMenuInspectorTitle()
{
    return NSLocalizedString(@"Data Inspector", "Hex viewer context menu item");
}

NSString *ArchiveColumnNameTitle()
{
    return NSLocalizedString(@"Name", "Archive viewer column header");
}

NSString *ArchiveColumnSizeTitle()
{
    return NSLocalizedString(@"Size", "Archive viewer column header");
}

NSString *ArchiveColumnModifiedTitle()
{
    return NSLocalizedString(@"Modified", "Archive viewer column header");
}

NSString *ArchiveBadgeEncryptedTitle()
{
    return NSLocalizedString(@"Encrypted", "Archive viewer encrypted badge");
}

NSString *ArchiveStatusInspecting()
{
    return NSLocalizedString(@"Inspecting archive…", "Archive viewer loading state");
}

NSString *ArchiveStatusEmptyTitle()
{
    return NSLocalizedString(@"Empty archive", "Archive viewer empty state title");
}

NSString *ArchiveStatusEmptyDetail()
{
    return NSLocalizedString(@"This archive contains no files or folders.", "Archive viewer empty state detail");
}

NSString *ArchiveStatusTruncatedTitle()
{
    return NSLocalizedString(@"Listing truncated", "Archive viewer all-omitted truncated state title");
}

NSString *ArchiveStatusTruncatedDetail()
{
    return NSLocalizedString(@"No entries could be shown within inspection safety limits.",
                             "Archive viewer all-omitted truncated state detail");
}

NSString *ArchiveStatusDeferredStreamingTitle()
{
    return NSLocalizedString(@"Large streaming archive", "Archive viewer deferred large streaming title");
}

NSString *ArchiveStatusDeferredRemoteTitle()
{
    return NSLocalizedString(@"Remote archive", "Archive viewer deferred remote archive title");
}

NSString *ArchiveStatusDeferredDetailFormat()
{
    return NSLocalizedString(@"Compressed size is %@. Listing contents requires reading the archive stream.",
                             "Archive viewer deferred scan detail");
}

NSString *ArchiveStatusEncryptedTitle()
{
    return NSLocalizedString(@"Encrypted Archive", "Archive viewer encrypted headers state title");
}

NSString *ArchiveStatusEncryptedDetail()
{
    return NSLocalizedString(
        @"Headers are password-protected. Press Enter in the panel to enter the password and browse.",
        "Archive viewer encrypted headers state detail");
}

NSString *ArchiveStatusNotArchiveTitle()
{
    return NSLocalizedString(@"Unable to inspect archive", "Archive viewer unsupported or corrupt archive title");
}

NSString *ArchiveStatusNotArchiveDetail()
{
    return NSLocalizedString(@"This file is not a valid or supported archive format.",
                             "Archive viewer unsupported or corrupt archive detail");
}

NSString *ArchiveStatusErrorTitle()
{
    return NSLocalizedString(@"Unable to inspect archive", "Archive viewer error state title");
}

NSString *ArchiveActionScanContents()
{
    return NSLocalizedString(@"Scan Contents", "Archive viewer action button");
}

NSString *ArchiveActionViewAsHex()
{
    return NSLocalizedString(@"View as Hex", "Archive viewer action button");
}

NSString *ArchiveActionQuickLook()
{
    return NSLocalizedString(@"Quick Look", "Archive viewer action button");
}

NSString *ArchiveMenuCopyPath()
{
    return NSLocalizedString(@"Copy Path", "Archive viewer context menu item");
}

NSString *ArchiveMenuCopyName()
{
    return NSLocalizedString(@"Copy Name", "Archive viewer context menu item");
}

NSString *ArchiveMenuExpandAll()
{
    return NSLocalizedString(@"Expand All", "Archive viewer context menu item");
}

NSString *ArchiveMenuCollapseAll()
{
    return NSLocalizedString(@"Collapse All", "Archive viewer context menu item");
}

NSString *ArchiveNoticeTruncatedFormat()
{
    return NSLocalizedString(@"Showing first %zu entries. Press Enter in the panel to browse the full archive.",
                             "Archive viewer truncation notice");
}

NSString *ArchiveNoticeEncryptedEntries()
{
    return NSLocalizedString(@"Contains encrypted entries. Press Enter in the panel to extract with a password.",
                             "Archive viewer encrypted entries notice");
}

NSString *ArchiveSummaryCountsFormat()
{
    return NSLocalizedString(@"%zu folders, %zu files", "Archive viewer summary counts");
}

NSString *ArchiveSummaryCountsTruncatedFormat()
{
    return NSLocalizedString(@"%zu+ folders, %zu+ files", "Archive viewer truncated summary counts");
}

NSString *ArchiveFilterMatchesFormat()
{
    return NSLocalizedString(@"%zu items", "Archive viewer filter match count");
}

NSString *ArchiveFilterNotFoundInPartialStatus()
{
    return NSLocalizedString(@"Not in listed items", "Archive viewer filter zero matches on truncated listing");
}

} // namespace nc::viewer::localizable
