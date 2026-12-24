// Copyright (C) 2017-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "Pasteboard.h"
#include <VFS/VFS.h>
#include <Utility/StringExtras.h>
#include <optional>

namespace nc::panel {

static std::optional<NSInteger> g_WrittenGeneralChangeCount;
static NSString *g_WrittenOtherPasteboardName = nil;
static NSInteger g_WrittenOtherChangeCount = 0;

bool PasteboardSupport::WriteURLSPBoard(const std::vector<VFSListingItem> &_items, NSPasteboard *_pasteboard)
{
    if( !_pasteboard )
        return false;

    const auto urls = [[NSMutableArray alloc] initWithCapacity:_items.size()];
    for( const auto &i : _items ) {
        if( i.Host()->IsNativeFS() ) {
            const std::string path = i.Path();
            if( NSURL *const url = [NSURL fileURLWithFileSystemRepresentation:path.c_str()
                                                                  isDirectory:i.IsDir()
                                                                relativeToURL:nil] ) {
                [urls addObject:url];
            }
        }
    }

    if( urls.count == 0 )
        return false;

    [_pasteboard clearContents];
    if( ![_pasteboard writeObjects:urls] )
        return false;

    if( [_pasteboard.name isEqualToString:NSPasteboardNameGeneral] ) {
        g_WrittenGeneralChangeCount = _pasteboard.changeCount;
    }
    else {
        g_WrittenOtherPasteboardName = _pasteboard.name;
        g_WrittenOtherChangeCount = _pasteboard.changeCount;
    }
    return true;
}

bool PasteboardSupport::HoldsWrittenURLs(NSPasteboard *_pasteboard)
{
    if( !_pasteboard )
        return false;
    if( [_pasteboard.name isEqualToString:NSPasteboardNameGeneral] )
        return g_WrittenGeneralChangeCount.has_value() && _pasteboard.changeCount == *g_WrittenGeneralChangeCount;
    return g_WrittenOtherPasteboardName != nil && [_pasteboard.name isEqualToString:g_WrittenOtherPasteboardName] &&
           _pasteboard.changeCount == g_WrittenOtherChangeCount;
}

} // namespace nc::panel
