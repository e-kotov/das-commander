// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include "Modes.h"
#include <chrono>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

// UltraViewer: Quick Look previews of slow kinds of files are kept ready after the Viewer leaves them,
// and are loaded in the background while the file cursor rests on them, so the Viewer shows them at once.
// - Quick Look can't stop a load once it has started: its helper finishes the work even when the preview
//   is dropped. Loads are therefore limited where they start, and a preview the Viewer leaves while it
//   is still loading is kept rather than wasted.
// - Only slow kinds are kept or preloaded. Other files already preview in tens of milliseconds and would
//   only push the slow ones out.
namespace nc::viewer::ultra {

inline constexpr auto PreparePreviewsKey = "viewer.ultraViewer.preparePreviews";
inline constexpr auto InLowPowerModeKey = "viewer.ultraViewer.inLowPowerMode";
// -1 picks a default from the Mac's memory; 0 keeps none.
inline constexpr auto KeptPreviewsKey = "viewer.ultraViewer.keptPreviews";

// How long the file cursor has to rest on a file before its preview is loaded in the background.
inline constexpr std::chrono::milliseconds RestDelay{250};
// An EPUB keeps Quick Look busy for several seconds of CPU; background loads of books start at most this
// often, counting books the Viewer opens itself.
inline constexpr std::chrono::seconds BookLoadSpacing{10};
// A kept preview that hasn't been shown again for this long is dropped.
inline constexpr std::chrono::minutes KeptPreviewIdleLimit{5};
inline constexpr int MaxKeptPreviews = 50;
// Smaller PDFs preview in tens of milliseconds.
inline constexpr uint64_t LargePDFSize = 20ull * 1024 * 1024;

enum class PreviewKind : uint8_t {
    Fast,     // Not kept or preloaded.
    Office,   // Word, Excel and PowerPoint: the previewer is slow to start.
    Book,     // EPUB: takes several seconds to draw whatever its size.
    LargePDF, // Takes seconds to draw all its pages.
};
[[nodiscard]] PreviewKind PreviewKindFor(std::string_view _path, uint64_t _size) noexcept;

// The number of previews kept when the setting is left at its default.
[[nodiscard]] int DefaultKeptPreviews(uint64_t _physical_memory) noexcept;
// The setting's value in effect: -1 (or any negative) means the default, anything else is capped.
[[nodiscard]] int EffectiveKeptPreviews(int _configured, uint64_t _physical_memory) noexcept;

// Whether UltraViewer may keep or load previews in the current power state.
[[nodiscard]] bool AllowedInPowerState(bool _low_power, bool _allowed_in_low_power) noexcept;

struct PreloadCheck {
    bool enabled = false;
    bool low_power = false;
    bool allowed_in_low_power = false;
    // The file is on the native file system, not on a remote connection or in an archive.
    bool native_host = false;
    // The cursor was moved by a key press or a click, not by opening a folder or launching.
    bool user_initiated = false;
    // A preview of this file is already kept.
    bool already_kept = false;
    // The setting allows keeping at least one preview.
    bool can_keep = false;
    PreviewKind kind = PreviewKind::Fast;
    // The mode the Viewer would open the file in.
    std::optional<ViewMode> mode;
    // Time since the last book load started; empty if none.
    std::optional<std::chrono::nanoseconds> since_last_book_load;
};
[[nodiscard]] bool ShouldPreload(const PreloadCheck &_check) noexcept;

// A file as it was when its preview was made; a preview of a changed file is never shown.
struct FileIdentity {
    std::string path;
    int64_t modified_ns = 0;
    uint64_t size = 0;
    // The volume the file is on, whatever path leads to it.
    uint64_t device = 0;
    bool operator==(const FileIdentity &) const noexcept = default;
};

// The order and lifetime of kept previews, oldest use first. Entries are identified by the caller's ids.
class KeptPreviews
{
public:
    using Clock = std::chrono::steady_clock;

    // Keeps a preview, replacing any kept preview of the same path. Returns the ids to drop: the replaced
    // one, and the least recently used ones beyond the capacity (possibly the new one when it is zero).
    std::vector<uint64_t> Keep(const FileIdentity &_file, uint64_t _id, Clock::time_point _now, size_t _capacity);

    struct Taken {
        // The kept preview of this file, which is no longer kept.
        std::optional<uint64_t> match;
        // A preview of an older version of the file, to drop.
        std::optional<uint64_t> stale;
    };
    // Hands out the kept preview of a file if it still matches the file's current identity and hasn't
    // been unused for _idle_limit.
    Taken Take(const FileIdentity &_current, Clock::time_point _now, std::chrono::nanoseconds _idle_limit);

    // A preview of this version of the file is kept.
    [[nodiscard]] bool Holds(const FileIdentity &_current) const noexcept;

    // Drops what hasn't been used for _idle_limit, beyond the capacity, on a volume, or everything.
    std::vector<uint64_t> Expire(Clock::time_point _now, std::chrono::nanoseconds _idle_limit);
    std::vector<uint64_t> Trim(size_t _capacity);
    std::vector<uint64_t> RemoveOnDevice(uint64_t _device);
    std::vector<uint64_t> Clear();

    [[nodiscard]] size_t Size() const noexcept;

private:
    struct Entry {
        FileIdentity file;
        uint64_t id;
        Clock::time_point last_used;
    };
    // Oldest use first.
    std::vector<Entry> m_Entries;
};

} // namespace nc::viewer::ultra
