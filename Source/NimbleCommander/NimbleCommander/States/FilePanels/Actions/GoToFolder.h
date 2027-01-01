// Copyright (C) 2017-2024 Michael Kazakov. Subject to GNU General Public License version 3.
#pragma once

#include "DefaultAction.h"
#include <Panel/NetworkConnectionsManager.h>

@class PanelController;

namespace nc::config {
class Config;
}

namespace nc::panel::actions {

void OpenArchiveInPanel(std::string _path, VFSHostPtr _host, PanelController *_panel);

// external dependencies:
// - nc::bootstrap::NativeVFSHostInstance()

struct GoToFolder final : PanelAction {
    void Perform(PanelController *_target, id _sender) const override;
};

struct GoToHomeFolder final : PanelAction {
    void Perform(PanelController *_target, id _sender) const override;
};

struct GoToDocumentsFolder final : PanelAction {
    void Perform(PanelController *_target, id _sender) const override;
};

struct GoToDesktopFolder final : PanelAction {
    void Perform(PanelController *_target, id _sender) const override;
};

struct GoToDownloadsFolder final : PanelAction {
    void Perform(PanelController *_target, id _sender) const override;
};

struct GoToApplicationsFolder final : PanelAction {
    void Perform(PanelController *_target, id _sender) const override;
};

struct GoToUtilitiesFolder final : PanelAction {
    void Perform(PanelController *_target, id _sender) const override;
};

struct GoToLibraryFolder final : PanelAction {
    void Perform(PanelController *_target, id _sender) const override;
};

struct GoToRootFolder final : PanelAction {
    void Perform(PanelController *_target, id _sender) const override;
};

struct GoToProcessesList final : PanelAction {
    void Perform(PanelController *_target, id _sender) const override;
};

struct GoToFavoriteLocation final : PanelAction {
    GoToFavoriteLocation(NetworkConnectionsManager &_net_mgr);
    void Perform(PanelController *_target, id _sender) const override;

private:
    NetworkConnectionsManager &m_NetMgr;
};

struct GoToEnclosingFolder final : PanelAction {
    [[nodiscard]] bool Predicate(PanelController *_target) const override;
    void Perform(PanelController *_target, id _sender) const override;
};

struct GoIntoFolder final : PanelAction {
    GoIntoFolder(bool _force_checking_for_archive = false, const nc::config::Config *_config = nullptr);
    [[nodiscard]] bool Predicate(PanelController *_target) const override;
    [[nodiscard]] bool ValidateMenuItem(PanelController *_target, NSMenuItem *_item) const override;
    void Perform(PanelController *_target, id _sender) const override;

private:
    const bool m_ForceArchivesChecking;
    const nc::config::Config *m_Config;
};

}; // namespace nc::panel::actions
