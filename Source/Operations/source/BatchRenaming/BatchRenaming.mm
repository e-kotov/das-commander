// Copyright (C) 2017-2025 Michael Kazakov. Subject to GNU General Public License version 3.
#include "BatchRenaming.h"
#include "BatchRenamingJob.h"
#include <Operations/Localizable.h>
#include <VFS/VFS.h>

#include "../AsyncDialogResponse.h"
#include "../GenericErrorDialog.h"
#include "../Internal.h"
#include "../ModalDialogResponses.h"
#include <memory>

// TODO: remove once callback results are no longer wrapped into 'int'
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wold-style-cast"

namespace nc::ops {

BatchRenaming::BatchRenaming(std::vector<std::string> _src_paths,
                             std::vector<std::string> _dst_paths,
                             std::shared_ptr<VFSHost> _vfs)
{
    if( _src_paths.size() != _dst_paths.size() )
        throw std::logic_error("BatchRenaming: invalid parameters");

    SetTitle(Caption(_src_paths));

    m_Job = std::make_unique<BatchRenamingJob>(std::move(_src_paths), std::move(_dst_paths), _vfs);
    m_Job->m_OnRenameError = [this](Error _err, const std::string &_path, VFSHost &_vfs) {
        return (Callbacks::RenameErrorResolution)OnRenameError(_err, _path, _vfs);
    };
}

BatchRenaming::~BatchRenaming()
{
    Wait();
}

Job *BatchRenaming::GetJob() noexcept
{
    return m_Job.get();
}

std::vector<BatchRenaming::CompletedRename> BatchRenaming::CompletedRenames() const
{
    const auto raw = m_Job->CompletedRenames();
    std::vector<CompletedRename> out;
    out.reserve(raw.size());
    for( const auto &r : raw )
        out.push_back(
            CompletedRename{.src_path = r.src_path, .dst_path = r.dst_path, .original_stat = r.original_stat});
    return out;
}

VFSHostPtr BatchRenaming::Host() const
{
    return m_Job->Host();
}

int BatchRenaming::OnRenameError(Error _err, const std::string &_path, VFSHost &_vfs)
{
    if( m_SkipAll || !IsInteractive() )
        return m_SkipAll ? (int)Callbacks::RenameErrorResolution::Skip : (int)Callbacks::RenameErrorResolution::Stop;

    const auto ctx = std::make_shared<AsyncDialogResponse>();
    ShowGenericDialog(GenericDialog::AbortSkipSkipAllRetry,
                      localizable::BatchRenamingFailedToRenameMessage(),
                      _err,
                      {_vfs, _path},
                      ctx);
    WaitForDialogResponse(ctx);

    if( ctx->response == NSModalResponseSkip )
        return (int)Callbacks::RenameErrorResolution::Skip;
    else if( ctx->response == NSModalResponseSkipAll ) {
        m_SkipAll = true;
        return (int)Callbacks::RenameErrorResolution::Skip;
    }
    else if( ctx->response == NSModalResponseRetry )
        return (int)Callbacks::RenameErrorResolution::Retry;
    else
        return (int)Callbacks::RenameErrorResolution::Stop;
}

std::string BatchRenaming::Caption(const std::vector<std::string> &_paths)
{
    return [NSString localizedStringWithFormat:localizable::BatchRenamingBatchRenamingTitle(),
                                               [NSNumber numberWithUnsignedLong:_paths.size()]]
        .UTF8String;
}

} // namespace nc::ops

#pragma clang diagnostic pop
