// Copyright (C) 2014-2024 Michael Kazakov. Subject to GNU General Public License version 3.
#include "ProcessSheetController.h"
#include <Base/dispatch_cpp.h>
#include <Base/CommonPaths.h>
#include <atomic>
#include <filesystem>
#include <cassert>

static const std::chrono::nanoseconds g_ShowDelay = std::chrono::milliseconds{150};

static NSBundle *Bundle() noexcept
{
    static NSBundle *const bundle = []() -> NSBundle * {
        const std::filesystem::path packaged = "Contents/Resources/CUIResources.bundle";
        const std::filesystem::path non_packaged = "CUIResources.bundle";
        const std::filesystem::path base = nc::base::CommonPaths::AppBundle();

        if( const auto path = base / packaged; std::filesystem::is_directory(path) ) {
            // packaged structure
            NSString *const ns_path = [NSString stringWithUTF8String:path.c_str()];
            return [NSBundle bundleWithPath:ns_path];
        }
        if( const auto path = base / non_packaged; std::filesystem::is_directory(path) ) {
            // non-packaged structure
            NSString *const ns_path = [NSString stringWithUTF8String:path.c_str()];
            return [NSBundle bundleWithPath:ns_path];
        }
        return nil;
    }();
    assert(bundle != nil);
    return bundle;
}

@interface ProcessSheetController ()
@property(nonatomic) IBOutlet NSTextField *titleTextField;
@property(nonatomic) IBOutlet NSProgressIndicator *progressIndicator;
@end

@implementation ProcessSheetController {
    bool m_Running;       // main queue only
    bool m_ShowScheduled; // main queue only
    std::atomic_bool m_UserCancelled;
    std::atomic_bool m_ClientClosed;
    std::atomic<double> m_Progress;
    std::atomic_bool m_ProgressDispatchPending;
}

@synthesize OnCancelOperation;
@synthesize titleTextField;
@synthesize progressIndicator;

- (bool)userCancelled
{
    return m_UserCancelled.load(std::memory_order_acquire);
}

- (id)init
{
    // NEED EVEN MOAR GCD HACKS!!
    if( nc::dispatch_is_main_queue() ) {
        const auto nib_path = [Bundle() pathForResource:@"ProcessSheetController" ofType:@"nib"];
        self = [super initWithWindowNibPath:nib_path owner:self];
        (void)self.window;
    }
    else {
        __block ProcessSheetController *me = self;
        dispatch_sync(dispatch_get_main_queue(), ^{
          const auto nib_path = [Bundle() pathForResource:@"ProcessSheetController" ofType:@"nib"];
          me = [super initWithWindowNibPath:nib_path owner:me];
          (void)me.window;
        });
        self = me;
    }
    if( self ) {
        m_Progress.store(0., std::memory_order_relaxed);
        m_ProgressDispatchPending.store(false, std::memory_order_relaxed);
        m_Running = false;
        m_ShowScheduled = false;
        m_UserCancelled.store(false, std::memory_order_relaxed);
        m_ClientClosed.store(false, std::memory_order_relaxed);
    }
    return self;
}

- (void)windowDidLoad
{
    [super windowDidLoad];
    self.window.movableByWindowBackground = true;
}

- (IBAction)OnCancel:(id) [[maybe_unused]] _sender
{
    m_UserCancelled.store(true, std::memory_order_release);
    if( self.OnCancelOperation )
        self.OnCancelOperation();

    [self Discard];
}

- (void)Show
{
    dispatch_or_run_in_main_queue([self] {
        if( self->m_Running || self->m_ShowScheduled || self->m_ClientClosed.load(std::memory_order_acquire) )
            return;
        self->m_ShowScheduled = true;
        __weak ProcessSheetController *const weak_self = self;
        dispatch_to_main_queue_after(g_ShowDelay, [weak_self] {
            ProcessSheetController *const me = weak_self;
            if( me == nil )
                return;
            me->m_ShowScheduled = false;
            if( me->m_ClientClosed.load(std::memory_order_acquire) || me->m_Running )
                return;
            [me showWindow:me];
            me->m_Running = true;
        });
    });
}

- (void)Close
{
    m_ClientClosed.store(true, std::memory_order_release);
    // Keep self alive until the main-queue close finishes even if a background caller immediately drops its ref.
    dispatch_or_run_in_main_queue([self] {
        if( !self->m_Running )
            return;
        [self.window close];
        self->m_Running = false;
    });
}

- (void)Discard
{
    dispatch_or_run_in_main_queue([self] {
        if( !self->m_Running )
            return;
        [self.window close];
        self->m_Running = false;
    });
}

- (void)setTitle:(NSString *)title
{
    if( nc::dispatch_is_main_queue() ) {
        self.titleTextField.stringValue = title;
    }
    else {
        dispatch_async(dispatch_get_main_queue(), [=] { self.titleTextField.stringValue = title; });
    }
}

- (NSString *)title
{
    if( nc::dispatch_is_main_queue() ) {
        return self.titleTextField.stringValue;
    }
    else {
        NSString *result = nil;
        dispatch_sync(dispatch_get_main_queue(), [=, &result] { result = self.titleTextField.stringValue; });
        return result;
    }
}

- (void)setProgress:(double)progress
{
    const double prev = m_Progress.exchange(progress, std::memory_order_seq_cst);
    if( prev == progress )
        return;
    if( nc::dispatch_is_main_queue() ) {
        self.progressIndicator.doubleValue = progress;
    }
    else if( !m_ProgressDispatchPending.exchange(true, std::memory_order_seq_cst) ) {
        __weak ProcessSheetController *const weak_self = self;
        dispatch_to_main_queue([weak_self] {
            if( ProcessSheetController *const me = weak_self ) {
                me->m_ProgressDispatchPending.store(false, std::memory_order_seq_cst);
                me.progressIndicator.doubleValue = me->m_Progress.load(std::memory_order_seq_cst);
            }
        });
    }
}

- (double)progress
{
    return m_Progress.load(std::memory_order_acquire);
}

@end
