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

TEST_CASE(PREFIX "HasControlCharacters")
{
    CHECK(!HasControlCharacters("ls -la | grep 'x'"));
    CHECK(!HasControlCharacters("echo\ttab"));
    CHECK(!HasControlCharacters("Grüße"));
    CHECK(HasControlCharacters("ls\nrm -rf x"));
    CHECK(HasControlCharacters("ls\r"));
    CHECK(HasControlCharacters(std::string_view("a\0b", 3)));
    CHECK(HasControlCharacters("a\x1b[31m"));
    CHECK(HasControlCharacters("a\x7f"));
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
    SECTION("The shell is already in the folder")
    {
        CHECK(ComposeShellInput("ls -la", "/Users/me/", "/Users/me/") == "ls -la\n");
        CHECK(ComposeShellInput("ls -la", "/Users/me", "/Users/me/") == "ls -la\n");
    }
    SECTION("The shell is elsewhere or its folder is unknown")
    {
        CHECK(ComposeShellInput("ls", "/Users/me/My Folder/", "/tmp/") == "cd '/Users/me/My Folder' && ls\n");
        CHECK(ComposeShellInput("ls", "/Users/me", "") == "cd '/Users/me' && ls\n");
        CHECK(ComposeShellInput("make", "/", "/tmp/") == "cd '/' && make\n");
    }
    SECTION("No folder means the shell's current one")
    {
        CHECK(ComposeShellInput("ls", "", "/tmp/") == "ls\n");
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

TEST_CASE(PREFIX "History navigation")
{
    History h;
    SECTION("Empty history")
    {
        CHECK(h.Previous("typed") == std::nullopt);
        CHECK(h.Next() == std::nullopt);
    }
    SECTION("Up walks back, Down walks forward and returns to the typed text")
    {
        h.Add("one");
        h.Add("two");
        h.Add("three");
        CHECK(h.Next() == std::nullopt);
        CHECK(h.Previous("draft") == "three");
        CHECK(h.Previous("three") == "two");
        CHECK(h.Previous("two") == "one");
        CHECK(h.Previous("one") == std::nullopt);
        CHECK(h.Next() == "two");
        CHECK(h.Next() == "three");
        CHECK(h.Next() == "draft");
        CHECK(h.Next() == std::nullopt);
        CHECK(h.Previous("draft 2") == "three");
    }
    SECTION("Adding ends the navigation")
    {
        h.Add("one");
        h.Add("two");
        CHECK(h.Previous("") == "two");
        CHECK(h.Previous("two") == "one");
        h.Add("one");
        CHECK(h.Entries() == std::vector<std::string>{"two", "one"});
        CHECK(h.Previous("") == "one");
    }
    SECTION("Reset forgets the position and the draft")
    {
        h.Add("one");
        CHECK(h.Previous("draft") == "one");
        h.ResetNavigation();
        CHECK(h.Next() == std::nullopt);
        CHECK(h.Previous("") == "one");
        CHECK(h.Next() == "");
    }
}

#undef PREFIX
