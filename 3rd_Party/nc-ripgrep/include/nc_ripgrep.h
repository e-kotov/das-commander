// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct nc_rg_literal nc_rg_literal_t;
// Copies the pattern. Share the returned handle across readers and free after the last read.
nc_rg_literal_t *nc_rg_literal_new(const uint8_t *pattern, size_t length);
// Returns SIZE_MAX if no match was found.
size_t nc_rg_literal_find(const nc_rg_literal_t *matcher, const uint8_t *text, size_t length);
void nc_rg_literal_free(nc_rg_literal_t *matcher);

#ifdef __cplusplus
}
#endif
