// Copyright (C) 2026 Das Commander contributors. Subject to GNU General Public License version 3.
#include "Tests.h"
#include <Operations/BatchRenamingDialog.h>
#include <Operations/CompressDialog.h>
#include <Operations/FilenameTextControl.h>

@interface NCOpsBatchRenamingDialog (ForkDialogActionsTests)
- (IBAction)onContextMenuRemoveItem:(id _Nullable)_sender;
- (void)removeItemAtIndex:(size_t)_index;
@end

@interface ForkDialogTestTable : NSTableView
@property(nonatomic) NSInteger testClickedRow;
@end

@implementation ForkDialogTestTable
@synthesize testClickedRow;

- (NSInteger)clickedRow
{
    return self.testClickedRow;
}

- (NSInteger)numberOfRows
{
    return 2;
}
@end

@interface ForkBatchRenameDialogProbe : NCOpsBatchRenamingDialog
@property(nonatomic) NSInteger removedIndex;
@end

@implementation ForkBatchRenameDialogProbe
@synthesize removedIndex;

- (void)removeItemAtIndex:(size_t)_index
{
    self.removedIndex = static_cast<NSInteger>(_index);
}
@end

@interface NCOpsCompressDialog (ForkDialogActionsTests)
- (IBAction)onCompress:(id _Nullable)_sender;
@end

namespace {

class SingleDirectoryCompletion : public nc::ops::DirectoryPathAutoCompetion
{
public:
    std::vector<std::string> PossibleCompletions(const std::string & /*_path*/) override { return {"directory"}; }

    std::string Complete(const std::string & /*_path*/, const std::string &_completion) override
    {
        return "/tmp/" + _completion + "/";
    }
};

} // namespace

TEST_CASE("Batch Rename removal ignores rows outside the filename table")
{
    [NSApplication sharedApplication];
    ForkDialogTestTable *table = [[ForkDialogTestTable alloc] initWithFrame:NSMakeRect(0, 0, 100, 30)];
    ForkBatchRenameDialogProbe *dialog = [[ForkBatchRenameDialogProbe alloc] initWithWindow:nil];
    [dialog setValue:table forKey:@"FilenamesTable"];
    dialog.removedIndex = -100;

    table.testClickedRow = -1;
    [dialog onContextMenuRemoveItem:nil];
    CHECK(dialog.removedIndex == -100);

    table.testClickedRow = table.numberOfRows;
    [dialog onContextMenuRemoveItem:nil];
    CHECK(dialog.removedIndex == -100);

    table.testClickedRow = 1;
    [dialog onContextMenuRemoveItem:nil];
    CHECK(dialog.removedIndex == 1);
}

TEST_CASE("Compression action rejects stale validation with an empty password")
{
    NCOpsCompressDialog *dialog = [[NCOpsCompressDialog alloc] initWithWindow:nil];
    [dialog setValue:@"/tmp/archive.zip" forKey:@"destinationString"];
    [dialog setValue:@YES forKey:@"protectWithPassword"];
    [dialog setValue:@"" forKey:@"passwordString"];
    [dialog setValue:@YES forKey:@"validInput"];

    [dialog onCompress:nil];

    CHECK(dialog.destination.empty());
    CHECK_FALSE([[dialog valueForKey:@"validInput"] boolValue]);
}

TEST_CASE("Path autocomplete notifies the field editor after replacing its text")
{
    [NSApplication sharedApplication];
    NSTextView *editor = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 30)];
    editor.string = @"/tmp/di";
    NCFilepathAutoCompletionDelegate *delegate = [NCFilepathAutoCompletionDelegate new];
    delegate.completion = std::make_shared<SingleDirectoryCompletion>();
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 100, 30)];

    __block BOOL notified = NO;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    id observer = [center addObserverForName:NSTextDidChangeNotification
                                      object:editor
                                       queue:nil
                                  usingBlock:^([[maybe_unused]] NSNotification *_notification) {
                                    notified = YES;
                                  }];
    const BOOL handled = [delegate control:field textView:editor doCommandBySelector:@selector(complete:)];
    [center removeObserver:observer];

    CHECK(handled);
    CHECK([editor.string isEqualToString:@"/tmp/directory/"]);
    CHECK(notified);
}
