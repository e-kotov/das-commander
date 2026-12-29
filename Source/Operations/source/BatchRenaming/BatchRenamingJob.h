// Copyright (C) 2017-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once
#include <mutex>

#include "../Job.h"
#include <VFS/VFS.h>

namespace nc::ops {

struct BatchRenamingJobCallbacks {
    enum class RenameErrorResolution : uint8_t {
        Stop,
        Skip,
        Retry
    };
    std::function<RenameErrorResolution(Error _err, const std::string &_path, VFSHost &_vfs)> m_OnRenameError =
        [](Error, const std::string &, VFSHost &) { return RenameErrorResolution::Stop; };
};

class BatchRenamingJob final : public Job, public BatchRenamingJobCallbacks
{
public:
    BatchRenamingJob(std::vector<std::string> _src_paths,
                     std::vector<std::string> _dst_paths,
                     std::shared_ptr<VFSHost> _vfs);
    ~BatchRenamingJob() override;

    struct CompletedRename {
        std::string src_path;
        std::string dst_path;
        VFSStat original_stat{};
    };

    [[nodiscard]] std::vector<CompletedRename> CompletedRenames() const;
    [[nodiscard]] const std::shared_ptr<VFSHost> &Host() const noexcept { return m_VFS; }

private:
    void Perform() override;
    bool RenameSingle(const std::string &_src,
                      const std::string &_dst,
                      const std::string &_error_report_path,
                      bool _record = true);
    std::expected<void, Error> TryExclusiveOrSameInodeRename(const std::string &_src, const std::string &_dst) const;

    std::vector<std::string> m_Source;
    std::vector<std::string> m_Destination;
    std::shared_ptr<VFSHost> m_VFS;
    mutable std::mutex m_ResultMutex;
    std::vector<CompletedRename> m_CompletedRenames;
};

} // namespace nc::ops
