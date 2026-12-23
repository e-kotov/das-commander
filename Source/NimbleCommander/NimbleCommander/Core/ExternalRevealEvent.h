// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Apple Event path decoding adapted from cfanmaoli/nimble-commander commit 1436e87.

#pragma once

#include <Cocoa/Cocoa.h>
#include <CoreServices/CoreServices.h>
#include <Utility/StringExtras.h>
#include <filesystem>
#include <string>
#include <utility>
#include <vector>

namespace nc::core {

inline NSString *FilePathFromDescriptor(NSAppleEventDescriptor *_desc)
{
    NSAppleEventDescriptor *const file_url = [_desc coerceToDescriptorType:typeFileURL];
    NSData *const data = file_url.data;
    if( data.length == 0 )
        return nil;
    NSString *const url_string = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if( url_string.length == 0 )
        return nil;
    NSURL *const url = [NSURL URLWithString:url_string];
    if( !url.isFileURL || (url.host.length != 0 && ![url.host isEqualToString:@"localhost"]) )
        return nil;
    return url.path.isAbsolutePath ? url.path : nil;
}

inline NSArray<NSString *> *RevealPathsFromAppleEvent(NSAppleEventDescriptor *_event)
{
    NSAppleEventDescriptor *const direct = [_event paramDescriptorForKeyword:keyDirectObject];
    NSMutableArray<NSString *> *const paths = [NSMutableArray array];
    if( direct.descriptorType == typeAEList ) {
        for( NSInteger index = 1; index <= direct.numberOfItems; ++index )
            if( NSString *const path = FilePathFromDescriptor([direct descriptorAtIndex:index]) )
                [paths addObject:path];
    }
    else if( NSString *const path = FilePathFromDescriptor(direct) ) {
        [paths addObject:path];
    }
    return paths;
}

inline std::pair<std::vector<std::string>, bool> RevealPathsInParent(NSArray<NSString *> *_paths)
{
    std::vector<std::string> paths;
    std::filesystem::path parent;
    bool saw_root = false;
    for( NSString *path_string in _paths ) {
        const auto *const raw = path_string.fileSystemRepresentationSafe;
        if( raw == nullptr || raw[0] != '/' )
            continue;
        std::string path{raw};
        while( path.size() > 1 && path.back() == '/' )
            path.pop_back();
        if( path == "/" ) {
            saw_root = true;
            continue;
        }
        const auto item_parent = std::filesystem::path(path).parent_path();
        if( parent.empty() )
            parent = item_parent;
        if( item_parent == parent )
            paths.push_back(std::move(path));
    }
    return {std::move(paths), saw_root};
}

} // namespace nc::core
