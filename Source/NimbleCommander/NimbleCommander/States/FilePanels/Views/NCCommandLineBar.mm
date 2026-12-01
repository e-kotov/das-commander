// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
#include "NCCommandLineBar.h"
#include "../Helpers/PanelCommandLine.h"
#include <Utility/ObjCpp.h>
#include <Utility/StringExtras.h>

using nc::panel::cmdline::History;

static const double g_Height = 28.;

@implementation NCCommandLineBar {
    History *m_History;
    NSTextField *m_Prompt;
    NSTextField *m_Field;
    NSTextField *m_Message;
}

@synthesize delegate;

- (instancetype)initWithHistory:(History &)_history
{
    self = [super initWithFrame:NSMakeRect(0, 0, 400, g_Height)];
    if( self ) {
        m_History = &_history;

        m_Prompt = [NSTextField labelWithString:@""];
        m_Prompt.translatesAutoresizingMaskIntoConstraints = false;
        m_Prompt.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
        m_Prompt.textColor = NSColor.secondaryLabelColor;
        m_Prompt.lineBreakMode = NSLineBreakByTruncatingHead;
        m_Prompt.cell.usesSingleLineMode = true;
        [m_Prompt setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 1
                                           forOrientation:NSLayoutConstraintOrientationHorizontal];
        [m_Prompt setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                             forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:m_Prompt];

        m_Field = [NSTextField textFieldWithString:@""];
        m_Field.translatesAutoresizingMaskIntoConstraints = false;
        m_Field.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
        m_Field.bezelStyle = NSTextFieldSquareBezel;
        m_Field.usesSingleLineMode = true;
        m_Field.cell.scrollable = true;
        m_Field.cell.wraps = false;
        m_Field.placeholderString = NSLocalizedString(@"Folder or file to go to, or !command to run in the terminal",
                                                      "Placeholder of the command line below the panels");
        m_Field.delegate = self;
        [m_Field setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1
                            forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:m_Field];

        m_Message = [NSTextField labelWithString:@""];
        m_Message.translatesAutoresizingMaskIntoConstraints = false;
        m_Message.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
        m_Message.textColor = NSColor.systemRedColor;
        m_Message.lineBreakMode = NSLineBreakByTruncatingTail;
        m_Message.cell.usesSingleLineMode = true;
        m_Message.hidden = true;
        [m_Message setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 2
                                            forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:m_Message];

        const auto views = NSDictionaryOfVariableBindings(m_Prompt, m_Field, m_Message);
        [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:
                                                     @"|-(8)-[m_Prompt]-(4)-[m_Field(>=120)]-(6)-[m_Message]-(8)-|"
                                                                     options:NSLayoutFormatAlignAllCenterY
                                                                     metrics:nil
                                                                       views:views]];
        [self addConstraint:[NSLayoutConstraint constraintWithItem:m_Field
                                                         attribute:NSLayoutAttributeCenterY
                                                         relatedBy:NSLayoutRelationEqual
                                                            toItem:self
                                                         attribute:NSLayoutAttributeCenterY
                                                        multiplier:1
                                                          constant:0]];
        // Long folders and messages are truncated rather than squeezing the field.
        for( NSView *view in @[m_Prompt, m_Message] )
            [self addConstraint:[NSLayoutConstraint constraintWithItem:view
                                                             attribute:NSLayoutAttributeWidth
                                                             relatedBy:NSLayoutRelationLessThanOrEqual
                                                                toItem:self
                                                             attribute:NSLayoutAttributeWidth
                                                            multiplier:0.4
                                                              constant:0]];
    }
    return self;
}

- (double)preferredHeight
{
    return g_Height;
}

- (NSString *)prompt
{
    return m_Prompt.stringValue;
}

- (void)setPrompt:(NSString *)_prompt
{
    m_Prompt.stringValue = _prompt ? _prompt : @"";
    m_Prompt.toolTip = _prompt;
}

- (NSString *)text
{
    return m_Field.stringValue;
}

- (void)setText:(NSString *)_text
{
    m_Field.stringValue = _text ? _text : @"";
    [self moveCaretToEnd];
}

- (bool)isEditing
{
    NSResponder *const responder = self.window.firstResponder;
    if( responder == m_Field )
        return true;
    // While editing, the window's field editor is the first responder, and the field is its delegate.
    if( auto text_view = nc::objc_cast<NSTextView>(responder) )
        return text_view.isFieldEditor && text_view.delegate == static_cast<id>(m_Field);
    return false;
}

- (void)focus
{
    if( !self.isEditing )
        [self.window makeFirstResponder:m_Field];
    [self moveCaretToEnd];
}

- (void)moveCaretToEnd
{
    if( NSText *const editor = m_Field.currentEditor )
        editor.selectedRange = NSMakeRange(m_Field.stringValue.length, 0);
}

- (void)showMessage:(NSString *)_message
{
    m_Message.stringValue = _message ? _message : @"";
    m_Message.toolTip = _message;
    m_Message.hidden = _message.length == 0;
}

- (void)clearMessage
{
    [self showMessage:nil];
}

- (void)controlTextDidChange:(NSNotification *) [[maybe_unused]] _notification
{
    [self clearMessage];
}

- (BOOL)control:(NSControl *) [[maybe_unused]] _control
               textView:(NSTextView *) [[maybe_unused]] _text_view
    doCommandBySelector:(SEL)_selector
{
    if( _selector == @selector(insertNewline:) ) {
        [self.delegate commandLineBar:self didSubmitLine:m_Field.stringValue];
        return true;
    }
    if( _selector == @selector(cancelOperation:) ) {
        [self.delegate commandLineBarDidCancel:self];
        return true;
    }
    if( _selector == @selector(moveUp:) ) {
        if( const auto line = m_History->Previous(m_Field.stringValue.UTF8String) )
            self.text = [NSString stringWithUTF8StdString:*line];
        return true;
    }
    if( _selector == @selector(moveDown:) ) {
        if( const auto line = m_History->Next() )
            self.text = [NSString stringWithUTF8StdString:*line];
        return true;
    }
    if( _selector == @selector(insertTab:) || _selector == @selector(insertBacktab:) ) {
        // Tab would move the focus somewhere along the key view loop; keep it in the command line.
        return true;
    }
    return false;
}

@end
