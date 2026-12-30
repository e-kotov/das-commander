// Copyright (C) 2017-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include "DirectoryCreationJob.h"
#include <VFS/Native.h>

namespace nc::ops {

DirectoryCreationJob::DirectoryCreationJob(const std::vector<std::string> &_directories_chain,
                                           const std::string &_root_folder,
                                           const VFSHostPtr &_vfs)
    : m_DirectoriesChain(_directories_chain), m_RootFolder(_root_folder), m_VFS(_vfs)
{
    Statistics().SetPreferredSource(Statistics::SourceType::Items);
}

DirectoryCreationJob::~DirectoryCreationJob() = default;

std::vector<std::pair<std::string, VFSStat>> DirectoryCreationJob::CreatedDirectories() const
{
    const std::lock_guard lock{m_ResultMutex};
    return m_CreatedDirectories;
}

void DirectoryCreationJob::Perform()
{
    Statistics().CommitEstimated(Statistics::SourceType::Items, m_DirectoriesChain.size());

    VFSHost::WriteBatchGuard batch(m_VFS);

    std::filesystem::path p = m_RootFolder;
    for( auto &s : m_DirectoriesChain ) {
        if( BlockIfPaused(); IsStopped() )
            return;

        p /= s;
        if( !MakeDir(p.native()) )
            return;

        Statistics().CommitProcessed(Statistics::SourceType::Items, 1);
    }

    if( const auto rc = batch.Commit([this] { return IsStopped(); }); !rc ) {
        if( !IsStopped() )
            std::ignore = m_OnError(rc.error(), p.native(), *m_VFS);
        Stop();
    }
}

bool DirectoryCreationJob::MakeDir(const std::string &_path)
{
    while( true ) {
        const std::expected<VFSStat, Error> st = m_VFS->Stat(_path, 0);
        if( !st )
            break;
        if( st->mode_bits.dir ) {
            return true;
        }
        else {
            switch( m_OnError(Error{Error::POSIX, EEXIST}, _path, *m_VFS) ) {
                case ErrorResolution::Retry:
                    continue;
                default:
                    Stop();
                    return false;
            }
        }
    }

    while( true ) {
        VFSStat created{};
        std::expected<void, Error> mkdir_rc;
        if( auto *const native = dynamic_cast<vfs::NativeHost *>(m_VFS.get()) ) {
            const auto result = native->CreateDirectoryWithStat(_path, m_CreateMode);
            if( result )
                created = *result;
            else
                mkdir_rc = m_VFS->CreateDirectory(_path, m_CreateMode);
        }
        else {
            mkdir_rc = m_VFS->CreateDirectory(_path, m_CreateMode);
        }
        if( mkdir_rc ) {
            const std::lock_guard lock{m_ResultMutex};
            m_CreatedDirectories.emplace_back(_path, created);
            return true;
        }
        switch( m_OnError(mkdir_rc.error(), _path, *m_VFS) ) {
            case ErrorResolution::Retry:
                continue;
            default:
                Stop();
                return false;
        }
    }
    return true;
}

} // namespace nc::ops
