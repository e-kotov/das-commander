// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "TableModeView.h"
#include "TableModeHost.h"
#include "Internal.h"
#include <Base/dispatch_cpp.h>
#include <Utility/StringExtras.h>
#include <VFS/VFSSeqToRandomWrapper.h>
#include <RoutedIO/RoutedIO.h>
#include <cstring>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <atomic>
#include <chrono>
#include <mutex>
#include <thread>

namespace {

NSString *CSSColor(NSColor *_color)
{
    NSColor *const rgb = [_color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if( !rgb )
        return @"";
    return [NSString stringWithFormat:@"rgba(%d,%d,%d,%.3f)",
                                      static_cast<int>(std::lround(rgb.redComponent * 255.)),
                                      static_cast<int>(std::lround(rgb.greenComponent * 255.)),
                                      static_cast<int>(std::lround(rgb.blueComponent * 255.)),
                                      rgb.alphaComponent];
}

bool IsDark(NSColor *_background)
{
    NSColor *const rgb = [_background colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if( !rgb )
        return false;
    const double luminance = (0.2126 * rgb.redComponent) + (0.7152 * rgb.greenComponent) + (0.0722 * rgb.blueComponent);
    return luminance < 0.5;
}

bool g_ReadsLocalFilesThroughVFS = false;
// For tests: the I/O route for local files instead of RoutedIO::Default.
nc::routedio::PosixIOInterface *g_LocalFileIO = nullptr;

// Test hooks: counters, and slow, small or failing reads as on a server.
std::atomic<long> g_VFSOpens{0};
std::atomic<long> g_VFSReads{0};
std::atomic<long> g_VFSReadLimit{0};
std::atomic<long> g_VFSReadDelayMicroseconds{0};
std::atomic<bool> g_VFSReadsFail{false};

std::string ErrorText(const nc::Error &_error)
{
    auto text = _error.LocalizedFailureReason();
    return text.empty() ? _error.Description() : text;
}

// A local file opened for the table; its descriptor is closed with it.
struct LocalFile {
    std::mutex lock;
    int fd = -1;
    std::string error;
    ~LocalFile()
    {
        if( fd >= 0 )
            ::close(fd); // the descriptor belongs to this process even when the helper opened it
    }
};

// The file the table reads, shared by the blocks that open and read it on background queues.
struct TableFileAccess {
    std::mutex lock;
    VFSFilePtr file;
    std::string error; // the last error, to show instead of rows
    ~TableFileAccess()
    {
        // Closing may talk to a server; never on the main queue.
        if( file )
            dispatch_to_background([file = std::move(file)] {});
    }
};

} // namespace

@implementation NCViewerTableModeView {
    std::filesystem::path m_Path;
    const nc::viewer::Theme *m_Theme;
    NCViewerTableModeHost *m_Host;
}

@synthesize host = m_Host;

- (void (^)(NSString *))cannotShow
{
    return m_Host.cannotShowTable;
}

- (void)setCannotShow:(void (^)(NSString *))_cannot_show
{
    m_Host.cannotShowTable = _cannot_show;
}

- (instancetype)initWithFrame:(NSRect)_frame
                         path:(const std::filesystem::path &)_path
                        theme:(const nc::viewer::Theme &)_theme
{
    self = [self initWithFrame:_frame theme:_theme];
    if( self )
        [self openPath:_path];
    return self;
}

- (instancetype)initWithFrame:(NSRect)_frame file:(VFSFilePtr)_file theme:(const nc::viewer::Theme &)_theme
{
    self = [self initWithFrame:_frame theme:_theme];
    if( self )
        [self attachToFile:std::move(_file)];
    return self;
}

+ (bool)readsLocalFilesThroughVFS
{
    return g_ReadsLocalFilesThroughVFS;
}

+ (void)setReadsLocalFilesThroughVFS:(bool)_value
{
    g_ReadsLocalFilesThroughVFS = _value;
}

+ (void)setLocalFileIOForTests:(nc::routedio::PosixIOInterface *)_io
{
    g_LocalFileIO = _io;
}

+ (long)vfsOpens
{
    return g_VFSOpens;
}

+ (long)vfsReads
{
    return g_VFSReads;
}

+ (void)setVFSReadLimit:(long)_bytes delay:(std::chrono::microseconds)_delay failing:(bool)_failing
{
    g_VFSReadLimit = _bytes;
    g_VFSReadDelayMicroseconds = static_cast<long>(_delay.count());
    g_VFSReadsFail = _failing;
}

- (instancetype)initWithFrame:(NSRect)_frame theme:(const nc::viewer::Theme &)_theme
{
    self = [super initWithFrame:_frame];
    if( self ) {
        self.translatesAutoresizingMaskIntoConstraints = false;
        m_Theme = &_theme;
        if( !NCViewerTableModeHost.resourceDirectory )
            NCViewerTableModeHost.resourceDirectory =
                [nc::viewer::Bundle().resourceURL URLByAppendingPathComponent:@"TableMode" isDirectory:true];

        m_Host = [[NCViewerTableModeHost alloc] initWithFrame:NSMakeRect(0, 0, _frame.size.width, _frame.size.height)];
        m_Host.translatesAutoresizingMaskIntoConstraints = false;
        [self addSubview:m_Host];
        const auto views = NSDictionaryOfVariableBindings(m_Host);
        [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"|-(==0)-[m_Host]-(==0)-|"
                                                                     options:0
                                                                     metrics:nil
                                                                       views:views]];
        [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-(==0)-[m_Host]-(==0)-|"
                                                                     options:0
                                                                     metrics:nil
                                                                       views:views]];
        [self themeHasChanged];
    }
    return self;
}

- (void)dealloc
{
    [m_Host close];
}

// A local file is opened as the Viewer opens it, through RoutedIO, so that a file readable only with
// the admin helper turned on can be shown as well, and read with pread from several threads.
// Hands one opening of a file to the table: its size, or -1 with the reason, and blocks that read and
// describe errors through the state of this opening only. The state, and the file with it, is released
// when the table no longer reads through this handle.
template <typename State>
static NCViewerTableFileHandle *
MakeHandle(std::shared_ptr<State> _state, int64_t _size, NSInteger (^_reader)(int64_t, void *, NSInteger))
{
    // _state is taken by value: the block keeps its own copy, not a reference to the caller's.
    const auto error = ^NSString *() {
      const std::lock_guard guard{_state->lock};
      return _state->error.empty() ? nil : [NSString stringWithUTF8StdString:_state->error];
    };
    return [[NCViewerTableFileHandle alloc] initWithSize:_size reader:_reader error:error];
}

// A local file is opened as the Viewer opens it, through RoutedIO, so that a file readable only with
// the admin helper turned on can be shown as well, and read with pread from several threads.
- (void)openPath:(const std::filesystem::path &)_path
{
    m_Path = _path;
    if( m_Path.empty() ) {
        [m_Host close];
        return;
    }
    const std::string path = m_Path.native();
    const auto opener = ^NCViewerTableFileHandle *(BOOL (^_is_cancelled)()) {
      const auto local = std::make_shared<LocalFile>();
      const auto reader = ^NSInteger(int64_t _offset, void *_buffer, NSInteger _count) {
        if( g_VFSReadsFail ) { // test hook
            const std::lock_guard guard{local->lock};
            local->error = std::strerror(EIO);
            return -1;
        }
        const ssize_t got = ::pread(local->fd, _buffer, static_cast<size_t>(_count), _offset);
        if( got < 0 ) {
            const std::lock_guard guard{local->lock};
            local->error = std::strerror(errno);
            return -1;
        }
        return static_cast<NSInteger>(got);
      };
      if( _is_cancelled() )
          return MakeHandle(local, -1, reader);
      auto &io = g_LocalFileIO ? *g_LocalFileIO : nc::routedio::RoutedIO::Default;
      const int fd = io.open(path.c_str(), O_RDONLY | O_CLOEXEC);
      struct stat st = {};
      if( fd < 0 || ::fstat(fd, &st) != 0 ) {
          local->error = std::strerror(errno);
          if( fd >= 0 )
              ::close(fd);
          return MakeHandle(local, -1, reader);
      }
      local->fd = fd;
      return MakeHandle(local, static_cast<int64_t>(st.st_size), reader);
    };
    [m_Host openWithName:[NSString stringWithUTF8StdString:path] opener:opener];
}

- (void)attachToFile:(VFSFilePtr)_file
{
    if( !_file ) {
        [self openPath:{}];
        return;
    }
    const auto host = _file->Host();
    const std::string path = _file->Path();
    const auto staged = std::dynamic_pointer_cast<VFSSeqToRandomROWrapperFile>(_file);
    if( !staged && host->IsNativeFS() && !g_ReadsLocalFilesThroughVFS ) {
        [self openPath:path];
        return;
    }
    m_Path = path;
    const auto opener = ^NCViewerTableFileHandle *(BOOL (^_is_cancelled)()) {
      ++g_VFSOpens;
      const auto access = std::make_shared<TableFileAccess>();
      const auto reader = ^NSInteger(int64_t _offset, void *_buffer, NSInteger _count) {
        ++g_VFSReads;
        if( const long delay = g_VFSReadDelayMicroseconds )
            std::this_thread::sleep_for(std::chrono::microseconds{delay});
        const long limit = g_VFSReadLimit;
        const auto count = static_cast<size_t>(limit > 0 ? std::min<NSInteger>(_count, limit) : _count);
        const std::lock_guard guard{access->lock};
        if( !access->file )
            return -1;
        const auto read = g_VFSReadsFail ? std::unexpected(nc::Error{nc::Error::POSIX, EIO})
                                         : access->file->ReadAt(_offset, _buffer, count);
        if( !read ) {
            access->error = ErrorText(read.error());
            return -1;
        }
        return static_cast<NSInteger>(*read);
      };
      VFSFilePtr opened;
      if( staged ) {
          opened = staged->Share(); // the staged data, read without copying
      }
      else {
          // A handle of its own, so the table never reads through the Viewer's handle at the same time.
          auto created = host->CreateFile(path);
          if( !created ) {
              access->error = ErrorText(created.error());
              return MakeHandle(access, -1, reader);
          }
          if( auto rc = (*created)->Open(VFSFlags::OF_Read, [_is_cancelled] { return _is_cancelled(); }); !rc ) {
              access->error = ErrorText(rc.error());
              return MakeHandle(access, -1, reader);
          }
          opened = *created;
      }
      const auto size = opened ? opened->Size() : std::unexpected(nc::Error{nc::Error::POSIX, EINVAL});
      if( !size ) {
          access->error = ErrorText(size.error());
          return MakeHandle(access, -1, reader);
      }
      access->file = std::move(opened);
      return MakeHandle(access, static_cast<int64_t>(*size), reader);
    };
    [m_Host openWithName:[NSString stringWithUTF8StdString:path] opener:opener];
}

- (NSResponder *)keyboardResponder
{
    return m_Host.webView ?: static_cast<NSResponder *>(self);
}

- (void)focusFilter
{
    [m_Host focusFilter];
}

- (void)drawRect:(NSRect) [[maybe_unused]] _dirty_rect
{
    const auto context = NSGraphicsContext.currentContext.CGContext;
    CGContextSetFillColorWithColor(context, m_Theme->ViewerBackgroundColor().CGColor);
    CGContextFillRect(context, NSRectToCGRect(self.bounds));
}

- (void)themeHasChanged
{
    NSColor *const background = m_Theme->ViewerBackgroundColor();
    NSFont *const font = m_Theme->Font();
    [m_Host setThemeWithBackground:CSSColor(background)
                              text:CSSColor(m_Theme->TextColor())
                         selection:CSSColor(m_Theme->ViewerSelectionColor())
                        fontFamily:font.familyName ?: @""
                          fontSize:font.pointSize
                            isDark:IsDark(background)];
    [self setNeedsDisplay:true];
}

@end
