// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#pragma once

#include <cstddef>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

// The logic behind the command line below the panels, kept free of AppKit so that it can be unit-tested.
namespace nc::panel::cmdline {

// What a line typed into the command line asks for.
struct ParsedLine {
    enum class Kind : unsigned char {
        // Nothing but whitespace.
        Empty,
        // A path, or "cd <path>": the active panel should go there.
        Navigate,
        // "!command": the command should run in a terminal.
        Run
    };

    Kind kind = Kind::Empty;

    // Navigate: the path as typed, with surrounding quotes and escaped spaces removed.
    // Run: the command after "!", without the leading and trailing whitespace. May be empty for a lone "!".
    std::string argument;
};

// Splits a line into one of the kinds above. "cd" alone means the home folder ("~"), "cd.." means "..".
ParsedLine Parse(std::string_view _line);

// Removes quotes around a whole path ('a b' or "a b") or, if it isn't quoted, shell escapes of spaces ("a\ b").
std::string Unquote(std::string_view _path);

// True if the path is relative to the home folder ("~" or "~/...").
bool IsHomeRelative(std::string_view _path) noexcept;

// Resolves a path against a base folder: absolute paths stay as they are, "~" means _home, anything else is
// relative to _base. "." and ".." are resolved lexically. The result is absolute and has no trailing slash,
// except for the root "/". Returns an empty string for an empty path.
std::string Resolve(std::string_view _path, std::string_view _base, std::string_view _home);

// True if the text contains line breaks or other control characters, which must never reach a shell: a pasted
// multi-line text would otherwise run several commands at once.
bool HasControlCharacters(std::string_view _text) noexcept;

// Quotes a string for a POSIX shell, zsh and tcsh alike: single quotes, with ' and ! (history expansion in
// tcsh) escaped outside of them.
std::string QuoteForShell(std::string_view _text);

// True if both paths name the same folder, ignoring trailing slashes.
bool SameFolder(std::string_view _a, std::string_view _b) noexcept;

// The text to type into a shell whose current folder is _shell_cwd to run _command in _folder, including the
// trailing newline. If the shell is elsewhere, it first changes to _folder and runs the command only if that
// worked.
std::string ComposeShellInput(std::string_view _command, std::string_view _folder, std::string_view _shell_cwd);

// The folder shown in front of the command line: the home folder is abbreviated as "~", the trailing slash is
// dropped except for the root folder.
std::string PromptPath(std::string_view _folder, std::string_view _home);

// A list of entered lines, the newest last, with Up/Down navigation like in a shell.
class History
{
public:
    static constexpr std::size_t DefaultCapacity = 50;

    explicit History(std::size_t _capacity = DefaultCapacity);

    // Adds a line as the newest one. Empty lines are ignored, an older identical line is removed. Ends any
    // navigation.
    void Add(std::string_view _line);

    // Replaces all entries, e.g. with the ones loaded from disk (oldest first). Ends any navigation.
    void Assign(const std::vector<std::string> &_entries);

    [[nodiscard]] const std::vector<std::string> &Entries() const noexcept;

    // Moves one entry back in time. _current is the text in the field; it is kept when navigation starts so that
    // Next() can return to it. Returns nothing if there is no older entry.
    std::optional<std::string> Previous(std::string_view _current);

    // Moves one entry forward in time. After the newest entry it returns the text that was in the field before
    // navigation started. Returns nothing if no navigation is going on.
    std::optional<std::string> Next();

    // Forgets the navigation position, e.g. when the field is cleared.
    void ResetNavigation() noexcept;

private:
    void ApplyCapacity();

    std::size_t m_Capacity;
    std::vector<std::string> m_Entries;
    // Index of the shown entry while navigating, m_Entries.size() when not navigating.
    std::size_t m_Position = 0;
    std::string m_Draft;
};

} // namespace nc::panel::cmdline
