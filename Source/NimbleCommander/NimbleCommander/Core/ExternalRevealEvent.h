// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Apple Event path decoding adapted from cfanmaoli/nimble-commander commit 1436e87.

#pragma once

#include <Cocoa/Cocoa.h>
#include <CoreServices/CoreServices.h>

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
    if( !url.isFileURL || (url.host.length != 0 && [url.host caseInsensitiveCompare:@"localhost"] != NSOrderedSame) )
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

} // namespace nc::core
