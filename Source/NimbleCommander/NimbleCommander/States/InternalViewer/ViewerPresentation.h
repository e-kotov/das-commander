// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <Config/Config.h>
#include <cstdint>

namespace nc::viewer {

enum class Presentation : std::uint8_t {
    SeparateWindow = 0,
    SameWindow = 1,
    OppositePanel = 2
};
inline constexpr auto PresentationConfigKey = "viewer.presentation";

inline bool ViewerUsesSameWindow(const config::Config &_config)
{
    const auto value = _config.GetInt(PresentationConfigKey);
    if( value == static_cast<int>(Presentation::SameWindow) )
        return true;
    if( value == static_cast<int>(Presentation::SeparateWindow) )
        return false;
    return _config.GetBool("viewer.modalMode");
}

inline Presentation ConfiguredViewerPresentation(const config::Config &_config)
{
    if( _config.GetInt(PresentationConfigKey) == static_cast<int>(Presentation::OppositePanel) )
        return Presentation::OppositePanel;
    return ViewerUsesSameWindow(_config) ? Presentation::SameWindow : Presentation::SeparateWindow;
}

} // namespace nc::viewer
