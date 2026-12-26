// Copyright (C) 2017-2026 Michael Kazakov. Subject to GNU General Public License version 3.
#include "Enter.h"
#include "GoToFolder.h"
#include "OpenFile.h"
#include "../Helpers/AppBundleBehavior.h"
#include "../PanelController.h"
#include "../PanelView.h"
#include <NimbleCommander/Bootstrap/Config.h>
#include <VFS/VFS.h>
#include <utility>

namespace nc::panel::actions {

Enter::Enter(const PanelAction &_open_files_action, FileOpener &_file_opener)
    : m_OpenFilesAction(_open_files_action), m_FileOpener(&_file_opener), m_GoIntoFolder(false)
{
}

Enter::Enter(const PanelAction &_open_files_action,
             SingleItemOpener _single_item_opener,
             const nc::config::Config &_config)
    : m_OpenFilesAction(_open_files_action),
      m_SingleItemOpener(std::move(_single_item_opener)),
      m_Config(&_config),
      m_GoIntoFolder(false, &_config)
{
}

bool Enter::Predicate(PanelController *_target) const
{
    return _target.view.item;
}

bool Enter::ValidateMenuItem(PanelController *_target, NSMenuItem *_item) const
{
    if( m_GoIntoFolder.Predicate(_target) ) {
        return m_GoIntoFolder.ValidateMenuItem(_target, _item);
    }

    return m_OpenFilesAction.ValidateMenuItem(_target, _item);
}

void Enter::Perform(PanelController *_target, id _sender) const
{
    if( m_GoIntoFolder.Predicate(_target) ) {
        m_GoIntoFolder.Perform(_target, _sender);
        return;
    }

    if( const auto item = _target.view.item ) {
        const auto &config = m_Config ? *m_Config : GlobalConfig();
        if( ShouldLaunchAppBundleOnEnter(item, ShouldLaunchAppBundlesOnEnterFromConfig(config), false) ) {
            if( m_SingleItemOpener )
                m_SingleItemOpener(item, _target);
            else if( m_FileOpener )
                OpenPanelItems({item}, _target, *m_FileOpener);
            return;
        }
    }

    m_OpenFilesAction.Perform(_target, _sender);
}

} // namespace nc::panel::actions
