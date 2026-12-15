// Copyright (C) 2013-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#include <VFS/VFS.h>
#include <Utility/UTI.h>
#include <functional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace nc::core {

class LauchServicesHandlers
{
public:
    static constexpr size_t kDeduplicateThreshold = 32;

    LauchServicesHandlers();
    LauchServicesHandlers(const VFSListingItem &_item, const nc::utility::UTIDB &_uti_db);
    LauchServicesHandlers(std::string_view _item_path, VFSHost &_host, const nc::utility::UTIDB &_uti_db);
    LauchServicesHandlers(const std::vector<LauchServicesHandlers> &_handlers_to_merge);
    // Handlers that were already looked up, e.g. supplied by tests.
    LauchServicesHandlers(std::vector<std::string> _handlers_paths,
                          std::string _default_handler_path,
                          std::string _uti);

    // Selects representative items when _items.size() > kDeduplicateThreshold by deduplicating on
    // (is_dir, host_is_native, ascii_lowercase_extension) so huge selections avoid thousands of
    // redundant LaunchServices IPC calls when populating the Open With submenu.
    static std::vector<size_t> SelectRepresentativeItemIndices(std::span<const VFSListingItem> _items);

    // Resolves a single common default handler path across all _paths, or returns empty if any
    // path has no default handler or differs. On native filesystems, checks every path
    // individually so per-file macOS default-app overrides are respected even above
    // kDeduplicateThreshold.
    static std::string
    CommonDefaultHandlerPath(std::span<const std::string> _paths, VFSHost &_host, const nc::utility::UTIDB &_uti_db);
    static std::string CommonDefaultHandlerPath(std::span<const std::string> _paths,
                                                const std::function<std::string(std::string_view)> &_resolve);

    [[nodiscard]] const std::vector<std::string> &HandlersPaths() const noexcept;
    [[nodiscard]] const std::string &DefaultHandlerPath() const noexcept; // may be empty after merge
    [[nodiscard]] const std::string &CommonUTI() const noexcept;          // may be empty after merge

private:
    std::vector<std::string> m_Paths;
    std::string m_UTI;
    std::string m_DefaultHandlerPath;
};

class LaunchServiceHandler
{
public:
    LaunchServiceHandler(const std::string &_handler_path); // may throw on fetch error

    [[nodiscard]] const std::string &Path() const noexcept;
    [[nodiscard]] NSString *Name() const noexcept;
    [[nodiscard]] NSImage *Icon() const noexcept;
    [[nodiscard]] NSString *Version() const noexcept;
    [[nodiscard]] NSString *Identifier() const noexcept;

    [[nodiscard]] bool SetAsDefaultHandlerForUTI(const std::string &_uti) const;

private:
    std::string m_Path;
    NSString *m_AppName;
    NSImage *m_AppIcon;
    NSString *m_AppVersion;
    NSString *m_AppID;
};

} // namespace nc::core
