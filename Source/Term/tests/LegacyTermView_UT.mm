// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Regression tests for the legacy terminal view (NCTermView / NCTermScrollView) fixes ported from
// Nimble Commander-Fork (cfanmaoli).
#include "Tests.h"

#include <InputTranslatorImpl.h>
#include <Screen.h>
#include <View.h>

#include <Cocoa/Cocoa.h>

#include <charconv>
#include <optional>
#include <span>
#include <string>
#include <string_view>

using namespace nc::term;

#define PREFIX "nc::term::LegacyTermView "

namespace {

NSEvent *MakeMouseEvent(NSEventType _type, NSPoint _location, NSEventModifierFlags _mods)
{
    return [NSEvent mouseEventWithType:_type
                              location:_location
                         modifierFlags:_mods
                             timestamp:0
                          windowNumber:0
                               context:nil
                           eventNumber:1
                            clickCount:1
                              pressure:1.0f];
}

struct SGRReport {
    int button = -1;
    int x = -1;
    int y = -1;
    bool press = false;
};

// Parses the first SGR mouse report ("ESC [ < b ; x ; y M|m") in _text.
std::optional<SGRReport> ParseSGRReport(std::string_view _text)
{
    const auto start = _text.find("\x1B[<");
    if( start == std::string_view::npos )
        return std::nullopt;
    _text.remove_prefix(start + 3);
    SGRReport report;
    int *const fields[3] = {&report.button, &report.x, &report.y};
    for( int i = 0; i < 3; ++i ) {
        const auto [ptr, ec] = std::from_chars(_text.data(), _text.data() + _text.size(), *fields[i]);
        if( ec != std::errc{} || ptr == _text.data() + _text.size() )
            return std::nullopt;
        const char delim = *ptr;
        if( i < 2 && delim != ';' )
            return std::nullopt;
        if( i == 2 ) {
            if( delim != 'M' && delim != 'm' )
                return std::nullopt;
            report.press = delim == 'M';
        }
        _text.remove_prefix(static_cast<size_t>(ptr - _text.data()) + 1);
    }
    return report;
}

struct LegacyViewFixture {
    LegacyViewFixture()
    {
        translator.SetOuput([this](std::span<const std::byte> _bytes) {
            output.append(reinterpret_cast<const char *>(_bytes.data()), _bytes.size());
        });
        translator.SetMouseReportingMode(InputTranslator::MouseReportingMode::SGR);
        view = [[NCTermView alloc] initWithFrame:NSMakeRect(0, 0, 800, 480)];
        [view AttachToScreen:&screen];
        [view AttachToInputTranslator:&translator];
        view.mouseEvents = Interpreter::RequestedMouseEvents::ButtonTracking;
    }

    Screen screen{80, 24};
    InputTranslatorImpl translator;
    std::string output;
    NCTermView *view = nil;
};

} // namespace

TEST_CASE(PREFIX "Option bypasses mouse tracking")
{
    @autoreleasepool {
        LegacyViewFixture f;

        [f.view rightMouseDown:MakeMouseEvent(NSEventTypeRightMouseDown, NSMakePoint(40, 40), 0)];
        const auto forwarded = ParseSGRReport(f.output);
        REQUIRE(forwarded.has_value());
        CHECK(forwarded->button == 2);
        CHECK(forwarded->press);

        f.output.clear();
        [f.view
            rightMouseDown:MakeMouseEvent(NSEventTypeRightMouseDown, NSMakePoint(40, 40), NSEventModifierFlagOption)];
        CHECK(f.output.empty());
    }
}

TEST_CASE(PREFIX "Mouse reports are clamped to the screen grid")
{
    @autoreleasepool {
        LegacyViewFixture f;

        // Far to the right of and below the 80x24 grid that occupies the top-left part of the view.
        [f.view rightMouseDown:MakeMouseEvent(NSEventTypeRightMouseDown, NSMakePoint(5000, -5000), 0)];
        const auto report = ParseSGRReport(f.output);
        REQUIRE(report.has_value());
        CHECK(report->x == 80);
        CHECK(report->y >= 1);
        CHECK(report->y <= 24);

        f.output.clear();
        [f.view rightMouseDown:MakeMouseEvent(NSEventTypeRightMouseDown, NSMakePoint(5000, 5000), 0)];
        const auto report2 = ParseSGRReport(f.output);
        REQUIRE(report2.has_value());
        CHECK(report2->x == 80);
        CHECK(report2->y >= 1);
        CHECK(report2->y <= 24);
    }
}
