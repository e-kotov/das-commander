// Copyright (C) 2017-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "Copying.h"
#include "CopyingJob.h"
#include "../AsyncDialogResponse.h"
#include "../GenericErrorDialog.h"
#include "../ModalDialogResponses.h"
#include <Base/dispatch_cpp.h>
#include <memory>
#include <mutex>

namespace nc::ops {

void Copying::SetRetryablePreflight(const std::shared_ptr<Copying> &_operation,
                                    std::function<bool(const VFSCancelChecker &)> _check,
                                    std::function<bool()> _request_retry)
{
    if( !_request_retry ) {
        _request_retry = [copy = _operation.get(), weak = std::weak_ptr<Copying>{_operation}] {
            if( !copy->IsInteractive() )
                return false;
            const auto response = std::make_shared<AsyncDialogResponse>();
            // Cancellation can finish the job before the main queue presents its dialog.
            dispatch_to_main_queue([weak, response] {
                const auto op = weak.lock();
                if( !op || op->m_Job->IsStopped() ) {
                    response->Abort();
                    return;
                }
                {
                    const std::lock_guard lock{response->lock};
                    if( response->response )
                        return;
                }
                const auto sheet = [[NCOpsGenericErrorDialog alloc] init];
                sheet.message = @"Could not prepare the external files.";
                sheet.errorMessage =
                    @"No files have been copied or moved. Retry the preparation or stop the operation.";
                AddButtonsForGenericDialog(GenericDialog::AbortRetry, sheet);
                op->Show(sheet.window, response);
            });
            copy->WaitForDialogResponse(response);
            const std::lock_guard lock{response->lock};
            return response->response == NSModalResponseRetry;
        };
    }
    _operation->SetPreflight([check = std::move(_check),
                              request_retry = std::move(_request_retry)](const VFSCancelChecker &_cancel_checker) {
        const auto cancelled = [&] { return _cancel_checker != nullptr && _cancel_checker(); };
        while( !cancelled() ) {
            if( check(_cancel_checker) )
                return !cancelled();
            if( cancelled() || !request_retry() )
                return false;
        }
        return false;
    });
}

} // namespace nc::ops
