// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include <VFSIcon/IconBuilderImpl.h>
#include <VFS/VFSListingInput.h>
#include <dirent.h>
#include <sys/stat.h>
#include "Tests.h"

using namespace nc::vfsicon;

namespace {

struct NativeStubHost final : VFSHost {
    NativeStubHost() : VFSHost("", nullptr, "ut_native") {}
    [[nodiscard]] bool IsNativeFS() const noexcept override { return true; }
};

struct AllowAll final : ExtensionsWhitelist {
    [[nodiscard]] bool AllowExtension(const std::string & /*_extension*/) const override { return true; }
};

struct RecordingThumbnailsCache final : QLThumbnailsCache {
    NSImage *ThumbnailIfHas(const std::string & /*_path*/, int /*_px_size*/) override { return nil; }
    void ProduceThumbnailAsync(const std::string & /*_path*/,
                               int /*_px_size*/,
                               const std::optional<FileStateHint> &_hint,
                               ThumbnailCallback _callback) override
    {
        ++requests;
        hint = _hint;
        _callback([[NSImage alloc] initWithSize:NSMakeSize(1., 1.)]);
    }
    int requests = 0;
    std::optional<FileStateHint> hint;
};

} // namespace

static VFSListingItem MakeItem(bool _symlink)
{
    nc::vfs::ListingInput input;
    input.hosts[0] = std::make_shared<NativeStubHost>();
    input.directories[0] = "/nonexistent-icon-builder-ut/";
    input.filenames.emplace_back("document.pdf");
    input.unix_modes.emplace_back(S_IFREG | 0644);
    input.unix_types.emplace_back(_symlink ? DT_LNK : DT_REG);
    input.sizes.insert(0, 1234);
    input.mtimes.insert(0, 5678);
    input.unix_flags.insert(0, 0);
    if( _symlink )
        input.symlinks.insert(0, "/nonexistent-icon-builder-ut/target.pdf");
    return VFSListing::Build(std::move(input))->Item(0);
}

TEST_CASE("IconBuilderImpl lets the thumbnails cache check the target of a symlink")
{
    // The listing keeps the link's own mtime: passing it on would keep serving the old thumbnail
    // after the target was edited without changing its size.
    const auto cache = std::make_shared<RecordingThumbnailsCache>();
    IconBuilderImpl builder{cache, nullptr, nullptr, nullptr, nullptr, std::make_shared<AllowAll>()};
    int callbacks = 0;
    const auto count = [&](const IconBuilder::BuildResult &) { ++callbacks; };

    builder.BuildRealIconAsync(MakeItem(false), 32, count, {});
    REQUIRE(cache->requests == 1);
    REQUIRE(cache->hint.has_value());
    CHECK(cache->hint->size == 1234);
    CHECK(cache->hint->mtime == 5678);

    builder.BuildRealIconAsync(MakeItem(true), 32, count, {});
    REQUIRE(cache->requests == 2);
    CHECK_FALSE(cache->hint.has_value());
    CHECK(callbacks == 2);
}
