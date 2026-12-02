// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <NimbleCommander/States/FilePanels/Helpers/PanelCommandLine.h>

#define PREFIX "nc::panel::cmdline "

using namespace nc::panel::cmdline;
using Kind = ParsedLine::Kind;

TEST_CASE(PREFIX "Parse recognises empty lines, paths, cd and commands")
{
    struct TC {
        std::string_view line;
        Kind kind;
        std::string_view argument;
    } const tcs[] = {
        {"", Kind::Empty, ""},
        {"   \t ", Kind::Empty, ""},
        {"/Users/me", Kind::Navigate, "/Users/me"},
        {"  ../foo  ", Kind::Navigate, "../foo"},
        {"~/Documents", Kind::Navigate, "~/Documents"},
        {"cd", Kind::Navigate, "~"},
        {"  cd  ", Kind::Navigate, "~"},
        {"cd ..", Kind::Navigate, ".."},
        {"cd..", Kind::Navigate, ".."},
        {"cd\t/tmp", Kind::Navigate, "/tmp"},
        {"cd   My Folder", Kind::Navigate, "My Folder"},
        {"cd 'My Folder'", Kind::Navigate, "My Folder"},
        {"cd My\\ Folder", Kind::Navigate, "My Folder"},
        {"\"/Volumes/Data Disk\"", Kind::Navigate, "/Volumes/Data Disk"},
        {"cdrom", Kind::Navigate, "cdrom"}, // a folder named "cdrom", not "cd rom"
        {"cd.", Kind::Navigate, "cd."},
        {"!ls -la", Kind::Run, "ls -la"},
        {"  !  make test  ", Kind::Run, "make test"},
        {"!", Kind::Run, ""},
        {"!cd /tmp", Kind::Run, "cd /tmp"},
        {"foo!", Kind::Navigate, "foo!"},
    };
    for( const auto &tc : tcs ) {
        INFO(tc.line);
        const ParsedLine parsed = Parse(tc.line);
        CHECK(parsed.kind == tc.kind);
        CHECK(parsed.argument == tc.argument);
    }
}

TEST_CASE(PREFIX "Unquote")
{
    CHECK(Unquote("'a b'") == "a b");
    CHECK(Unquote("\"a b\"") == "a b");
    CHECK(Unquote("'a b\"") == "'a b\"");
    CHECK(Unquote("a\\ b\\ c") == "a b c");
    CHECK(Unquote("a\\b") == "a\\b");
    CHECK(Unquote("'") == "'");
    CHECK(Unquote("") == "");
}

TEST_CASE(PREFIX "IsHomeRelative")
{
    CHECK(IsHomeRelative("~"));
    CHECK(IsHomeRelative("~/"));
    CHECK(IsHomeRelative("~/Documents"));
    CHECK(!IsHomeRelative("~user"));
    CHECK(!IsHomeRelative("/~"));
    CHECK(!IsHomeRelative("Documents"));
}

TEST_CASE(PREFIX "Resolve paths against a base folder")
{
    const std::string_view base = "/Users/me/Projects/";
    const std::string_view home = "/Users/me/";
    struct TC {
        std::string_view path;
        std::string_view expected;
    } const tcs[] = {
        {"", ""},
        {"/", "/"},
        {"/tmp", "/tmp"},
        {"/tmp/", "/tmp"},
        {"/tmp/../var/./log", "/var/log"},
        {"/..", "/"},
        {"~", "/Users/me"},
        {"~/", "/Users/me"},
        {"~/Documents/", "/Users/me/Documents"},
        {"~/..", "/Users"},
        {"~user", "/Users/me/Projects/~user"},
        {".", "/Users/me/Projects"},
        {"..", "/Users/me"},
        {"../..", "/Users"},
        {"../../../../..", "/"},
        {"src", "/Users/me/Projects/src"},
        {"src/main.cpp", "/Users/me/Projects/src/main.cpp"},
        {"./src/../docs", "/Users/me/Projects/docs"},
        {"My Folder", "/Users/me/Projects/My Folder"},
    };
    for( const auto &tc : tcs ) {
        INFO(tc.path);
        CHECK(Resolve(tc.path, base, home) == tc.expected);
    }

    // The base folder may come without a trailing slash, and the root is a valid base.
    CHECK(Resolve("..", "/Users/me/Projects", home) == "/Users/me");
    CHECK(Resolve("..", "/", home) == "/");
    CHECK(Resolve("etc", "/", home) == "/etc");
}

TEST_CASE(PREFIX "IsSafeText accepts ordinary text")
{
    CHECK(IsSafeText(""));
    CHECK(IsSafeText("ls -la | grep 'x' && echo \"$HOME\" # done"));
    CHECK(IsSafeText("Grüße/日本語/emoji 😀"));
    CHECK(IsSafeText("/Users/me/My Folder"));
    CHECK(IsSafeText("\u00A0\u00FF\u2027\u202A\U0010FFFF")); // the neighbours of the refused ranges
}

TEST_CASE(PREFIX "IsSafeText refuses control characters, separators and invalid UTF-8")
{
    const std::string_view unsafe[] = {
        "ls\nrm -rf x",              // line feed
        "ls\r",                      // carriage return
        "echo\ttab",                 // tab: completion in an interactive shell
        std::string_view("a\0b", 3), // NUL
        "x\x03touch /tmp/pwn",       // Ctrl+C
        "x\x15touch /tmp/pwn",       // Ctrl+U
        "a\x1b[31m",                 // escape sequence
        "a\x7f",                     // DEL
        "a\u0080b",                  // C1, first
        "a\u0085b",                  // NEL
        "a\u009Fb",                  // C1, last
        "echo ok\u2028; rm -rf ~",   // line separator
        "echo ok\u2029; rm -rf ~",   // paragraph separator
        "a\x80z",                    // a lone continuation byte
        "a\x9b"
        "31m",               // a raw C1 byte (CSI in 8-bit terminals)
        "a\xC0\x8A",         // overlong line feed
        "a\xE0\x80\x8A",     // overlong line feed, 3 bytes
        "a\xC2",             // truncated
        "a\xE2\x80",         // truncated
        "a\xED\xA0\x80",     // a surrogate
        "a\xF4\x90\x80\x80", // above U+10FFFF
        "a\xFF",             // never valid
    };
    for( const auto text : unsafe ) {
        INFO(text);
        CHECK(!IsSafeText(text));
    }
}

TEST_CASE(PREFIX "ToUTF8 keeps embedded NUL characters")
{
    const unichar chars[] = {'!', 'r', 'm', ' ', '~', '/', 0, 'x'};
    NSString *const with_nul = [NSString stringWithCharacters:chars length:std::size(chars)];
    const std::optional<std::string> utf8 = ToUTF8(with_nul);
    REQUIRE(utf8);
    CHECK(*utf8 == std::string_view("!rm ~/\0x", 8));
    CHECK(!IsSafeText(*utf8));
    CHECK(Parse(*utf8).argument.size() == 7);

    CHECK(ToUTF8(nil) == "");
    CHECK(ToUTF8(@"") == "");
    CHECK(ToUTF8(@"Grüße") == "Grüße");

    const unichar lone_surrogate[] = {'a', 0xD800, 'b'};
    CHECK(ToUTF8([NSString stringWithCharacters:lone_surrogate length:std::size(lone_surrogate)]) == std::nullopt);
}

TEST_CASE(PREFIX "QuoteForShell")
{
    CHECK(QuoteForShell("") == "''");
    CHECK(QuoteForShell("/Users/me/My Folder") == "'/Users/me/My Folder'");
    CHECK(QuoteForShell("it's") == "'it'\\''s'");
    CHECK(QuoteForShell("wow!") == "'wow'\\!''");
    CHECK(QuoteForShell("$HOME `x` *") == "'$HOME `x` *'");
}

TEST_CASE(PREFIX "SameFolder")
{
    CHECK(SameFolder("/a/b", "/a/b/"));
    CHECK(SameFolder("/a/b//", "/a/b"));
    CHECK(SameFolder("/", "/"));
    CHECK(!SameFolder("/a/b", "/a/bc"));
    CHECK(!SameFolder("/a", ""));
}

TEST_CASE(PREFIX "ComposeShellInput")
{
    using enum ShellKind;
    SECTION("The shell is already in the folder: the command is typed as it is")
    {
        for( const ShellKind shell : {Bash, ZSH, TCSH} ) {
            CHECK(ComposeShellInput("ls -la", "/Users/me/", "/Users/me/", shell) == "ls -la\n");
            CHECK(ComposeShellInput("ls -la", "/Users/me", "/Users/me/", shell) == "ls -la\n");
            CHECK(ComposeShellInput("echo hi!", "/Users/me", "/Users/me/", shell) == "echo hi!\n");
        }
    }
    SECTION("No folder means the shell's current one")
    {
        CHECK(ComposeShellInput("ls", "", "/tmp/", Bash) == "ls\n");
    }
    SECTION("The shell is elsewhere: a failed cd runs nothing of the command")
    {
        for( const ShellKind shell : {Bash, ZSH} ) {
            CHECK(ComposeShellInput("ls", "/Users/me/My Folder/", "/tmp/", shell) ==
                  "cd '/Users/me/My Folder' && eval 'ls'\n");
            CHECK(ComposeShellInput("ls", "/Users/me", "", shell) == "cd '/Users/me' && eval 'ls'\n");
            CHECK(ComposeShellInput("make", "/", "/tmp/", shell) == "cd '/' && eval 'make'\n");
            // Everything after "&&" is a single quoted word: ";", "||", "}" and "#" can't escape it.
            CHECK(ComposeShellInput("make; rm -rf build", "/a", "/tmp/", shell) ==
                  "cd '/a' && eval 'make; rm -rf build'\n");
            CHECK(ComposeShellInput("test -f ok || rm *", "/a", "/tmp/", shell) ==
                  "cd '/a' && eval 'test -f ok || rm *'\n");
            CHECK(ComposeShellInput("true; }; touch x; {", "/a", "/tmp/", shell) ==
                  "cd '/a' && eval 'true; }; touch x; {'\n");
            CHECK(ComposeShellInput("echo 'a!b' \"it's\" # c", "/a/it's!", "/tmp/", shell) ==
                  "cd '/a/it'\\''s'\\!'' && eval 'echo '\\''a'\\!'b'\\'' \"it'\\''s\" # c'\n");
            CHECK(ComposeShellInput("sleep 1 &", "/a", "/tmp/", shell) == "cd '/a' && eval 'sleep 1 &'\n");
        }
    }
    SECTION("tcsh repeats history substitution inside eval, so it isn't asked to change the folder")
    {
        CHECK(ComposeShellInput("ls", "/Users/me", "/tmp/", TCSH) == std::unexpected(RunResult::TcshInOtherFolder));
    }
    SECTION("Unknown shells are refused")
    {
        CHECK(ComposeShellInput("ls", "/tmp", "/tmp/", Unknown) == std::unexpected(RunResult::UnsupportedShell));
    }
    SECTION("Empty commands are refused")
    {
        CHECK(ComposeShellInput("", "/tmp", "/tmp/", Bash) == std::unexpected(RunResult::EmptyCommand));
        CHECK(ComposeShellInput("  ", "/tmp", "/tmp/", Bash) == std::unexpected(RunResult::EmptyCommand));
    }
    SECTION("Control characters in the command are refused")
    {
        for( const std::string_view command :
             {"ls\nrm -rf ~", "ls\trm", "x\x03rm", "x\x15rm", "ls\u2028rm", "ls\u0085rm", "ls\x80"} ) {
            INFO(command);
            CHECK(ComposeShellInput(command, "/tmp", "/tmp/", Bash) == std::unexpected(RunResult::UnsafeCommand));
            CHECK(ComposeShellInput(command, "/a", "/tmp/", ZSH) == std::unexpected(RunResult::UnsafeCommand));
        }
        CHECK(ComposeShellInput(std::string_view("rm ~/\0x", 7), "/tmp", "/tmp/", Bash) ==
              std::unexpected(RunResult::UnsafeCommand));
    }
    SECTION("Control characters in the folder are refused, also when no cd is needed")
    {
        for( const std::string_view folder : {"/tmp/x\x03touch pwn #",
                                              "/tmp/x\x15touch pwn #",
                                              "/tmp/x\ntouch pwn\n",
                                              "/tmp/x\ty",
                                              "/tmp/x\u2028y",
                                              "/tmp/x\u009By",
                                              "/tmp/x\x9By"} ) {
            INFO(folder);
            CHECK(ComposeShellInput("ls", folder, "/", Bash) == std::unexpected(RunResult::UnsafeFolder));
            CHECK(ComposeShellInput("ls", folder, folder, ZSH) == std::unexpected(RunResult::UnsafeFolder));
            CHECK(ComposeShellInput("ls", folder, folder, TCSH) == std::unexpected(RunResult::UnsafeFolder));
        }
        CHECK(ComposeShellInput("ls", std::string_view("/tmp/a\0b", 8), "/", Bash) ==
              std::unexpected(RunResult::UnsafeFolder));
    }
    SECTION("Long commands are refused")
    {
        const std::string longest(MaxCommandLength, 'x');
        CHECK(ComposeShellInput(longest, "/tmp", "/tmp/", Bash) == longest + "\n");
        CHECK(ComposeShellInput(longest + "x", "/tmp", "/tmp/", Bash) == std::unexpected(RunResult::CommandTooLong));
        // With changing the folder, the whole line must stay below the terminal's limit.
        CHECK(ComposeShellInput(longest, "/abcd", "/tmp/", Bash) == std::unexpected(RunResult::InputTooLong));
        const std::string many_quotes(300, '\'');
        CHECK(ComposeShellInput(many_quotes, "/a", "/tmp/", Bash) == std::unexpected(RunResult::InputTooLong));
        const std::string folder = "/" + std::string(99, 'f');
        const std::string fits(MaxShellInputLength - folder.size() - std::string_view("cd '' && eval ''\n").size(),
                               'x');
        CHECK(ComposeShellInput(fits, folder, "/tmp/", Bash)->size() == MaxShellInputLength);
        CHECK(ComposeShellInput(fits + "x", folder, "/tmp/", Bash) == std::unexpected(RunResult::InputTooLong));
    }
}

TEST_CASE(PREFIX "PromptPath")
{
    CHECK(PromptPath("/Users/me/", "/Users/me/") == "~");
    CHECK(PromptPath("/Users/me/Documents/", "/Users/me") == "~/Documents");
    CHECK(PromptPath("/Users/meandyou/", "/Users/me/") == "/Users/meandyou");
    CHECK(PromptPath("/", "/Users/me/") == "/");
    CHECK(PromptPath("/tmp/", "/") == "/tmp");
}

TEST_CASE(PREFIX "History keeps the newest entries without duplicates")
{
    History h(3);
    h.Add("a");
    h.Add("");
    h.Add("   ");
    h.Add("b");
    h.Add("a");
    CHECK(h.Entries() == std::vector<std::string>{"b", "a"});
    h.Add("c");
    h.Add("d");
    CHECK(h.Entries() == std::vector<std::string>{"a", "c", "d"});

    h.Assign({"x", "y", "x", "", "z", "w"});
    // A repeated line counts as the newer one, like with Add().
    CHECK(h.Entries() == std::vector<std::string>{"x", "z", "w"});
}

TEST_CASE(PREFIX "History doesn't remember lines starting with a space, or long ones")
{
    CHECK(History::ShouldRemember("!ls"));
    CHECK(History::ShouldRemember("~/Documents"));
    CHECK(!History::ShouldRemember(" !export TOKEN=secret"));
    CHECK(!History::ShouldRemember("\t!export TOKEN=secret"));
    CHECK(!History::ShouldRemember(""));
    CHECK(!History::ShouldRemember("  "));
    CHECK(History::ShouldRemember(std::string(History::MaxEntryLength, 'x')));
    CHECK(!History::ShouldRemember(std::string(History::MaxEntryLength + 1, 'x')));

    History h;
    h.Add("!ls");
    h.Add(" !export TOKEN=secret");
    h.Add(std::string(History::MaxEntryLength + 1, 'x'));
    CHECK(h.Entries() == std::vector<std::string>{"!ls"});

    // Also entries in an older state file are filtered.
    h.Assign({"!ls", " !secret", std::string(History::MaxEntryLength + 1, 'x'), "/tmp"});
    CHECK(h.Entries() == std::vector<std::string>{"!ls", "/tmp"});
}

TEST_CASE(PREFIX "HistoryCursor")
{
    History h;
    HistoryCursor c;
    SECTION("Empty history")
    {
        CHECK(c.Previous(h, "typed") == std::nullopt);
        CHECK(c.Next(h) == std::nullopt);
        CHECK(!c.IsNavigating());
    }
    SECTION("Up walks back, Down walks forward and returns to the typed text")
    {
        h.Add("one");
        h.Add("two");
        h.Add("three");
        CHECK(c.Next(h) == std::nullopt);
        CHECK(c.Previous(h, "draft") == "three");
        CHECK(c.Previous(h, "three") == "two");
        CHECK(c.Previous(h, "two") == "one");
        CHECK(c.Previous(h, "one") == std::nullopt);
        CHECK(c.Next(h) == "two");
        CHECK(c.Next(h) == "three");
        CHECK(c.Next(h) == "draft");
        CHECK(!c.IsNavigating());
        CHECK(c.Next(h) == std::nullopt);
        CHECK(c.Previous(h, "draft 2") == "three");
    }
    SECTION("Reset forgets the position and the draft")
    {
        h.Add("one");
        CHECK(c.Previous(h, "draft") == "one");
        c.Reset();
        CHECK(c.Next(h) == std::nullopt);
        CHECK(c.Previous(h, "") == "one");
        CHECK(c.Next(h) == "");
    }
    SECTION("Two cursors on one history don't disturb each other")
    {
        h.Add("one");
        h.Add("two");
        HistoryCursor other;
        CHECK(c.Previous(h, "mine") == "two");
        CHECK(other.Previous(h, "theirs") == "two");
        CHECK(other.Previous(h, "two") == "one");
        CHECK(c.Previous(h, "two") == "one");
        CHECK(c.Next(h) == "two");
        CHECK(c.Next(h) == "mine");
        CHECK(other.Next(h) == "two");
        CHECK(other.Next(h) == "theirs");
    }
    SECTION("The history may shrink while navigating")
    {
        h.Add("one");
        h.Add("two");
        h.Add("three");
        CHECK(c.Previous(h, "") == "three");
        CHECK(c.Previous(h, "") == "two");
        CHECK(c.Previous(h, "") == "one");
        h.Assign({"x"});
        CHECK(c.Next(h) == "");
        CHECK(c.Previous(h, "") == "x");
        h.Assign({});
        CHECK(c.Previous(h, "") == std::nullopt);
        CHECK(c.Next(h) == "");
    }
}

#undef PREFIX
