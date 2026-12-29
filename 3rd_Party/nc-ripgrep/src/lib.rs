// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
use memchr::memmem::Finder;
use std::slice;

pub struct LiteralMatcher(Finder<'static>);

/// The pattern must point to `len` readable bytes during this call.
#[no_mangle]
pub unsafe extern "C" fn nc_rg_literal_new(pattern: *const u8, len: usize) -> *mut LiteralMatcher {
    if pattern.is_null() || len == 0 || len > isize::MAX as usize {
        return std::ptr::null_mut();
    }
    let pattern = unsafe { slice::from_raw_parts(pattern, len) };
    Box::into_raw(Box::new(LiteralMatcher(Finder::new(pattern).into_owned())))
}

/// The matcher and haystack must remain live for the duration of this call.
/// A live matcher can be shared by concurrent readers.
#[no_mangle]
pub unsafe extern "C" fn nc_rg_literal_find(
    matcher: *const LiteralMatcher,
    haystack: *const u8,
    len: usize,
) -> usize {
    if matcher.is_null() || haystack.is_null() || len == 0 || len > isize::MAX as usize {
        return usize::MAX;
    }
    let matcher = unsafe { &*matcher };
    let haystack = unsafe { slice::from_raw_parts(haystack, len) };
    matcher.0.find(haystack).unwrap_or(usize::MAX)
}

/// Call once per matcher after all readers finish.
#[no_mangle]
pub unsafe extern "C" fn nc_rg_literal_free(matcher: *mut LiteralMatcher) {
    if !matcher.is_null() {
        drop(unsafe { Box::from_raw(matcher) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn copies_pattern_and_returns_first_exact_byte_offset() {
        let mut pattern = vec![0x00, b'A', 0xC3, 0xA9];
        let matcher = unsafe { nc_rg_literal_new(pattern.as_ptr(), pattern.len()) };
        pattern[1] = b'a';
        let haystack = [
            0x00, b'a', 0xC3, 0xA9, 0x00, b'A', 0xC3, 0xA9, 0x00, b'A', 0xC3, 0xA9,
        ];
        assert_eq!(
            unsafe { nc_rg_literal_find(matcher, haystack.as_ptr(), haystack.len()) },
            4
        );
        assert_eq!(
            unsafe { nc_rg_literal_find(matcher, haystack.as_ptr(), 7) },
            usize::MAX
        );
        unsafe { nc_rg_literal_free(matcher) };
    }
}
