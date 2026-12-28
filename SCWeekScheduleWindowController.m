//
//  SCWeekScheduleWindowController.m
//  SelfControl
//

#import "SCWeekScheduleWindowController.h"
#import "AppController.h"
#import "SCEmergencyExitWindowController.h"
#import "SCWeekGridView.h"
#import "SCBundleSidebarView.h"
#import "SCCalendarGridView.h"
#import "SCDayScheduleEditorController.h"
#import "SCBundleEditorController.h"
#import "SCTimezoneInfoWindowController.h"
#import "SCMenuBarController.h"
#import "SCUIUtilities.h"
#import "Block Management/SCScheduleManager.h"
#import "Block Management/SCBlockBundle.h"
#import "Block Management/SCWeeklySchedule.h"
#import "Block Management/SCRecurringScheduleCompiler.h"
#import "Common/SCLicenseManager.h"
#import "Common/SCSentry.h"
#import "SCMiscUtilities.h"
#import "SCLicenseWindowController.h"
#import "SCTravelTimezoneManager.h"
#include <errno.h>

#pragma mark - SCHoverableLinkButton (Private)

/// A button that shows shadow on hover to indicate clickability
@interface SCHoverableLinkButton : NSButton
@end

@implementation SCHoverableLinkButton {
    NSTrackingArea *_trackingArea;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_trackingArea) {
        [self removeTrackingArea:_trackingArea];
    }
    _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                 options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow)
                                                   owner:self
                                                userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

- (void)mouseEntered:(NSEvent *)event {
    [super mouseEntered:event];
    self.layer.shadowOpacity = 0.3;
    self.layer.shadowColor = [NSColor.labelColor CGColor];
    self.layer.shadowOffset = CGSizeMake(0, 1);
    self.layer.shadowRadius = 3.0;
}

- (void)mouseExited:(NSEvent *)event {
    [super mouseExited:event];
    self.layer.shadowOpacity = 0;
}

- (void)resetCursorRects {
    [super resetCursorRects];
    [self addCursorRect:self.bounds cursor:[NSCursor pointingHandCursor]];
}

@end

// Feature flag to switch between old grid and new calendar UI
static BOOL const kUseCalendarUI = YES;

@interface SCWeekScheduleWindowController () <NSWindowDelegate,
                                               SCWeekGridViewDelegate,
                                               SCBundleSidebarViewDelegate,
                                               SCCalendarGridViewDelegate,
                                               SCDayScheduleEditorDelegate,
                                               SCBundleEditorDelegate,
                                               SCMenuBarControllerDelegate>

// UI Elements
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSButton *settingsButton;
@property (nonatomic, strong) NSButton *editScheduleButton;
@property (nonatomic, strong) NSButton *cancelScheduleEditButton;
@property (nonatomic, strong) NSView *scheduleEditRulesView;
@property (nonatomic, strong) NSButton *resetScheduleEditButton;
@property (nonatomic, copy, nullable) NSDictionary<NSString *, SCWeeklySchedule *> *scheduleEditBaseline;
@property (nonatomic, strong, nullable) NSMutableDictionary<NSString *, SCWeeklySchedule *> *scheduleEditDraft;
@property (nonatomic, copy, nullable) NSString *scheduleEditGeneration;
@property (nonatomic) BOOL scheduleEditSaving;
@property (nonatomic, strong) NSView *statusView;
@property (nonatomic, strong) NSStackView *statusStackView;
@property (nonatomic, strong) SCWeekGridView *weekGridView;
@property (nonatomic, strong) NSScrollView *gridScrollView;
@property (nonatomic, strong) NSButton *addBundleButton;
@property (nonatomic, strong) NSButton *breakButton;
@property (nonatomic, strong) NSButton *emergencyUnlockButton;
@property (nonatomic, strong) NSButton *extendCommitmentButton;
@property (nonatomic, readwrite) BOOL commitmentExtensionInFlight;
@property (nonatomic, strong) NSButton *commitButton;
@property (nonatomic, strong) NSTextField *commitmentLabel;

// New Calendar UI Elements
@property (nonatomic, strong) SCBundleSidebarView *bundleSidebar;
@property (nonatomic, strong) NSTextField *admissionNotice;
@property (nonatomic, strong) NSTextField *timeZoneNotice;
@property (nonatomic, strong) SCCalendarGridView *calendarGridView;
@property (nonatomic, strong) SCHoverableLinkButton *travelingButton;
@property (nonatomic, copy, nullable) NSString *focusedBundleID;  // nil = All-Up state

// Week navigation
@property (nonatomic, assign) NSInteger currentWeekOffset; // 0 = this week, 1 = next week
@property (nonatomic, assign) NSInteger editingWeekOffset; // Week offset when day editor was opened

// Child controllers
@property (nonatomic, strong, nullable) SCDayScheduleEditorController *dayEditorController;
@property (nonatomic, strong, nullable) SCBundleEditorController *bundleEditorController;
@property (nonatomic, strong, nullable) SCLicenseWindowController *licenseWindowController;
@property (nonatomic, strong, nullable) SCEmergencyExitWindowController *emergencyExitWindowController;

// Flag to prevent redundant reloadData when grid updates schedule
@property (nonatomic, assign) BOOL isUpdatingFromGrid;

// Event monitor for Cmd+Q during alert sheets
@property (nonatomic, strong) id cmdQMonitor;

// Periodic refresh timer for active break countdown and NOW/status updates
@property (nonatomic, strong) NSTimer *refreshTimer;
@property (nonatomic, assign) NSInteger renderedMinute;
@property (nonatomic, assign) NSInteger renderedCalendarDayKey;
@property (nonatomic, assign) BOOL statusShowsActiveTimedBreak;

// Prevent the migration choice sheet from being presented more than once at a time.
@property (nonatomic, assign) BOOL migrationChoiceAlertPresented;
@property (nonatomic, assign) BOOL migrationChoiceDeferred;


@end

@implementation SCWeekScheduleWindowController

static void SCEmitEmergencyUnlockResult(NSString *outcome,
                                        BOOL settingsCleared,
                                        BOOL hostsClean,
                                        BOOL pfClean,
                                        NSDate *startedAt,
                                        NSNumber *appleScriptErrorCode) {
    NSUInteger durationMilliseconds = (NSUInteger)llround(
        MAX(0, [[NSDate date] timeIntervalSinceDate:startedAt]) * 1000.0);
    NSMutableDictionary<NSString *, id> *fields = [@{
        @"outcome": outcome,
        @"settings_cleared": @(settingsCleared),
        @"hosts_clean": @(hostsClean),
        @"pf_check": @(pfClean),
        @"duration_milliseconds": @(durationMilliseconds),
    } mutableCopy];
    if ([appleScriptErrorCode isKindOfClass:[NSNumber class]]) {
        fields[@"apple_script_error_code"] = appleScriptErrorCode;
    }
    SCTelemetryEventLevel level = [outcome isEqualToString:@"success"]
        ? SCTelemetryEventLevelInfo : SCTelemetryEventLevelError;
    [SCSentry captureTelemetryEvent:@"emergency.unlock_result" level:level fields:fields];
}

- (instancetype)init {
    NSRect frame = NSMakeRect(0, 0, MIN(1440, NSWidth(NSScreen.mainScreen.visibleFrame)), 1116);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
                                                   styleMask:(NSWindowStyleMaskTitled |
                                                             NSWindowStyleMaskClosable |
                                                             NSWindowStyleMaskMiniaturizable |
                                                             NSWindowStyleMaskResizable |
                                                             NSWindowStyleMaskFullSizeContentView)
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = @"Fence - Week Schedule";
    window.minSize = NSMakeSize(600, 500);
    window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;

    self = [super initWithWindow:window];
    if (self) {
        window.delegate = self;
        [self setupUI];
        [self setupMenuBar];
        [self setupNotifications];
        [self reloadData];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
    [self.refreshTimer invalidate];
}

- (void)setupUI {
    NSView *contentView = self.window.contentView;
    contentView.wantsLayer = YES;

    // Apply frosted glass styling
    [SCUIUtilities applyFrostedGlassStyleToWindow:self.window];

    // Create frosted glass background view
    NSVisualEffectView *frostedBackground = [SCUIUtilities createFrostedGlassViewWithFrame:contentView.bounds cornerRadius:16.0];
    frostedBackground.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [contentView addSubview:frostedBackground positioned:NSWindowBelow relativeTo:nil];

    CGFloat padding = 16;
    CGFloat topPadding = 32; // Extra space below traffic lights
    CGFloat y = contentView.bounds.size.height - topPadding;

    // Title
    y -= 30;
    self.titleLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(padding, y, 200, 24)];
    self.titleLabel.stringValue = @"Fence";
    self.titleLabel.font = [NSFont systemFontOfSize:20 weight:NSFontWeightBold];
    self.titleLabel.bezeled = NO;
    self.titleLabel.editable = NO;
    self.titleLabel.drawsBackground = NO;
    self.titleLabel.autoresizingMask = NSViewMinYMargin; // Stay pinned to top
    [contentView addSubview:self.titleLabel];

    // Keep Settings discoverable in the primary window as well as the app menu.
    CGFloat settingsButtonSize = 40.0;
    self.settingsButton = [[NSButton alloc] initWithFrame:NSMakeRect(contentView.bounds.size.width - padding - settingsButtonSize,
                                                                     y - 8.0,
                                                                     settingsButtonSize,
                                                                     settingsButtonSize)];
    self.settingsButton.image = [NSImage imageWithSystemSymbolName:@"gearshape"
                                           accessibilityDescription:@"Settings"];
    self.settingsButton.imagePosition = NSImageOnly;
    self.settingsButton.bezelStyle = NSBezelStyleTexturedRounded;
    self.settingsButton.bordered = NO;
    self.settingsButton.contentTintColor = NSColor.labelColor;
    self.settingsButton.toolTip = @"Settings";
    self.settingsButton.accessibilityLabel = @"Settings";
    self.settingsButton.target = (AppController *)NSApp.delegate;
    self.settingsButton.action = @selector(openPreferences:);
    self.settingsButton.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    [contentView addSubview:self.settingsButton];

    self.editScheduleButton = [NSButton buttonWithTitle:@"Edit Schedule" target:self
                                               action:@selector(editScheduleClicked:)];
    self.editScheduleButton.frame = NSMakeRect(NSMinX(self.settingsButton.frame) - 148, y - 8, 140, 40);
    self.editScheduleButton.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    self.editScheduleButton.bezelStyle = NSBezelStyleRounded;
    self.editScheduleButton.toolTip = @"Commitment active. Only changes that increase blocking are allowed.";
    [contentView addSubview:self.editScheduleButton];
    self.cancelScheduleEditButton = [NSButton buttonWithTitle:@"Cancel" target:self
                                                      action:@selector(cancelScheduleEdit:)];
    self.cancelScheduleEditButton.frame = NSMakeRect(NSMinX(self.editScheduleButton.frame) - 88, y - 8, 80, 40);
    self.cancelScheduleEditButton.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    self.cancelScheduleEditButton.hidden = YES;
    [contentView addSubview:self.cancelScheduleEditButton];

    // Status view - use semi-transparent background to work with frosted glass
    y -= 66; // 50px height + 16px gap
    self.statusView = [[NSView alloc] initWithFrame:NSMakeRect(padding, y, contentView.bounds.size.width - padding * 2, 50)];
    self.statusView.wantsLayer = YES;
    self.statusView.layer.backgroundColor = [[NSColor.whiteColor colorWithAlphaComponent:0.1] CGColor];
    self.statusView.layer.cornerRadius = 8;
    self.statusView.layer.borderWidth = 1.0;
    self.statusView.layer.borderColor = [NSColor.whiteColor colorWithAlphaComponent:0.15].CGColor;
    self.statusView.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin; // Stay pinned to top
    [contentView addSubview:self.statusView];

    self.statusStackView = [[NSStackView alloc] initWithFrame:NSMakeRect(12, 8, self.statusView.bounds.size.width - 24, 34)];
    self.statusStackView.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.statusStackView.spacing = 8;
    self.statusStackView.alignment = NSLayoutAttributeCenterY;
    self.statusStackView.distribution = NSStackViewDistributionFill; // Pills size to content
    self.statusStackView.autoresizingMask = NSViewWidthSizable;
    [self.statusView addSubview:self.statusStackView];

    // The iOS Edit rules strip, adapted to a wide native Mac calendar.
    self.scheduleEditRulesView = [[NSView alloc] initWithFrame:self.statusView.bounds];
    self.scheduleEditRulesView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.scheduleEditRulesView.hidden = YES;
    NSTextField *rulesLabel = [NSTextField labelWithString:@"Commitment active · Stricter edits only"];
    rulesLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    rulesLabel.textColor = NSColor.systemRedColor;
    rulesLabel.frame = NSMakeRect(12, 15, 282, 20);
    [self.scheduleEditRulesView addSubview:rulesLabel];
    self.admissionNotice = [NSTextField labelWithString:@""];
    self.admissionNotice.font = [NSFont systemFontOfSize:10];
    self.admissionNotice.textColor = NSColor.systemRedColor;
    self.admissionNotice.frame = NSMakeRect(12, 1, NSWidth(self.scheduleEditRulesView.bounds) - 24, 14);
    self.admissionNotice.autoresizingMask = NSViewWidthSizable;
    [self.scheduleEditRulesView addSubview:self.admissionNotice];
    NSButton *rulesInfo = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"info.circle"
                                                          accessibilityDescription:@"About stricter edits"]
                                           target:self action:@selector(showScheduleEditRules:)];
    rulesInfo.bordered = NO;
    rulesInfo.frame = NSMakeRect(294, 5, 40, 40);
    rulesInfo.toolTip = @"About stricter edits";
    [self.scheduleEditRulesView addSubview:rulesInfo];
    self.resetScheduleEditButton = [NSButton buttonWithTitle:@"Reset" target:self
                                                     action:@selector(resetScheduleEdit:)];
    self.resetScheduleEditButton.frame = NSMakeRect(NSWidth(self.statusView.bounds) - 92, 5, 80, 40);
    self.resetScheduleEditButton.autoresizingMask = NSViewMinXMargin;
    [self.scheduleEditRulesView addSubview:self.resetScheduleEditButton];
    [self.statusView addSubview:self.scheduleEditRulesView];

    // Main content area - either old grid or new calendar UI
    CGFloat bottomControlsHeight = 85; // Space for buttons at bottom
    CGFloat gapBelowStatus = 16; // Space between status bar and content
    CGFloat mainAreaHeight = y - bottomControlsHeight - gapBelowStatus;
    self.timeZoneNotice = [NSTextField labelWithString:@""];
    self.timeZoneNotice.frame = NSMakeRect(padding, y - gapBelowStatus, NSWidth(self.statusView.frame), gapBelowStatus);
    self.timeZoneNotice.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    self.timeZoneNotice.alignment = NSTextAlignmentCenter;
    self.timeZoneNotice.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    [contentView addSubview:self.timeZoneNotice];
    CGFloat sidebarWidth = 180;

    if (kUseCalendarUI) {
        // NEW CALENDAR UI: Sidebar on left + Calendar on right

        // Bundle sidebar
        self.bundleSidebar = [[SCBundleSidebarView alloc] initWithFrame:NSMakeRect(padding, bottomControlsHeight, sidebarWidth, mainAreaHeight)];
        self.bundleSidebar.delegate = self;
        self.bundleSidebar.autoresizingMask = NSViewHeightSizable | NSViewMaxXMargin;
        [contentView addSubview:self.bundleSidebar];

        // "Traveling?" button below sidebar (positioned at bottom, above main controls)
        CGFloat travelingButtonY = 16; // Keep clear of the bottom action row at minimum width.
        self.travelingButton = [[SCHoverableLinkButton alloc] initWithFrame:NSMakeRect(padding, travelingButtonY, sidebarWidth, 20)];
        self.travelingButton.title = @"Traveling?";
        self.travelingButton.bezelStyle = NSBezelStyleInline;
        self.travelingButton.bordered = NO;
        self.travelingButton.wantsLayer = YES;
        self.travelingButton.layer.masksToBounds = NO; // Allow shadow to show
        self.travelingButton.font = [NSFont systemFontOfSize:11];
        self.travelingButton.contentTintColor = [NSColor secondaryLabelColor];
        self.travelingButton.alphaValue = 1.0;
        self.travelingButton.target = self;
        self.travelingButton.action = @selector(travelingButtonClicked:);
        self.travelingButton.autoresizingMask = NSViewMaxYMargin | NSViewMaxXMargin;
        [contentView addSubview:self.travelingButton];

        // Calendar grid (to the right of sidebar)
        CGFloat calendarX = padding + sidebarWidth + padding;
        CGFloat calendarWidth = contentView.bounds.size.width - calendarX - padding;
        self.calendarGridView = [[SCCalendarGridView alloc] initWithFrame:NSMakeRect(calendarX, bottomControlsHeight, calendarWidth, mainAreaHeight)];
        self.calendarGridView.delegate = self;
        self.calendarGridView.showOnlyRemainingDays = NO;
        self.calendarGridView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [contentView addSubview:self.calendarGridView];

    } else {
        // OLD GRID UI: Week grid takes full width
        self.gridScrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(padding, bottomControlsHeight, contentView.bounds.size.width - padding * 2, mainAreaHeight)];
        self.gridScrollView.hasVerticalScroller = YES;
        self.gridScrollView.hasHorizontalScroller = NO;
        self.gridScrollView.autohidesScrollers = YES;
        self.gridScrollView.borderType = NSNoBorder;
        self.gridScrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

        self.weekGridView = [[SCWeekGridView alloc] initWithFrame:NSMakeRect(0, 0, self.gridScrollView.bounds.size.width, 300)];
        self.weekGridView.delegate = self;
        self.weekGridView.showOnlyRemainingDays = NO;

        self.gridScrollView.documentView = self.weekGridView;
        [contentView addSubview:self.gridScrollView];
    }

    // Bottom buttons - positioned at fixed location above window bottom
    CGFloat buttonY = 45;

    // Add Bundle button (only in old UI, sidebar has its own in new UI)
    if (!kUseCalendarUI) {
        self.addBundleButton = [[NSButton alloc] initWithFrame:NSMakeRect(padding, buttonY, 120, 30)];
        self.addBundleButton.title = @"+ Add Bundle";
        self.addBundleButton.bezelStyle = NSBezelStyleRounded;
        self.addBundleButton.target = self;
        self.addBundleButton.action = @selector(addBundleClicked:);
        self.addBundleButton.autoresizingMask = NSViewMaxYMargin;
        [contentView addSubview:self.addBundleButton];
    }

    // Break, emergency exit, and commitment controls.
    self.breakButton = [[NSButton alloc] initWithFrame:NSMakeRect(contentView.bounds.size.width - padding - 150 - 10 - 150 - 10 - 160 - 10 - 150, buttonY, 150, 30)];
    self.breakButton.title = @"Take Break (0)";
    self.breakButton.bezelStyle = NSBezelStyleRounded;
    self.breakButton.target = self;
    self.breakButton.action = @selector(breakButtonClicked:);
    self.breakButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    self.breakButton.toolTip = @"Ending a break early does not refund its credit.";
    [contentView addSubview:self.breakButton];

    // Emergency Unlock button (red, next to commit button)
    self.emergencyUnlockButton = [[NSButton alloc] initWithFrame:NSMakeRect(contentView.bounds.size.width - padding - 150 - 10 - 150 - 10 - 160, buttonY, 160, 30)];
    self.emergencyUnlockButton.bezelStyle = NSBezelStyleRounded;
    self.emergencyUnlockButton.target = self;
    self.emergencyUnlockButton.action = @selector(emergencyUnlockClicked:);
    self.emergencyUnlockButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin; // Stay at bottom-right
    [self updateEmergencyButtonTitle:@"Emergency Unlock"];
    [contentView addSubview:self.emergencyUnlockButton];

    self.extendCommitmentButton = [[NSButton alloc] initWithFrame:NSMakeRect(contentView.bounds.size.width - padding - 150 - 10 - 150, buttonY, 150, 30)];
    self.extendCommitmentButton.title = @"Extend Commitment";
    self.extendCommitmentButton.bezelStyle = NSBezelStyleRounded;
    self.extendCommitmentButton.target = self;
    self.extendCommitmentButton.action = @selector(extendCommitmentClicked:);
    self.extendCommitmentButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    self.extendCommitmentButton.hidden = YES;
    [contentView addSubview:self.extendCommitmentButton];

    self.commitButton = [[NSButton alloc] initWithFrame:NSMakeRect(contentView.bounds.size.width - padding - 150, buttonY, 150, 30)];
    self.commitButton.title = @"Commit";
    self.commitButton.bezelStyle = NSBezelStyleRounded;
    self.commitButton.target = self;
    self.commitButton.action = @selector(commitClicked:);
    self.commitButton.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin; // Stay at bottom-right
    [contentView addSubview:self.commitButton];

    // Commitment label - below the commit button
    NSRect actions = NSUnionRect(self.extendCommitmentButton.frame, self.commitButton.frame);
    self.commitmentLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(NSMinX(actions), buttonY - 20, NSWidth(actions), 20)];
    self.commitmentLabel.alignment = NSTextAlignmentRight;
    self.commitmentLabel.font = [NSFont systemFontOfSize:11];
    self.commitmentLabel.textColor = [NSColor secondaryLabelColor];
    self.commitmentLabel.bezeled = NO;
    self.commitmentLabel.editable = NO;
    self.commitmentLabel.drawsBackground = NO;
    self.commitmentLabel.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin; // Stay at bottom-right
    [contentView addSubview:self.commitmentLabel];
}

- (void)setupMenuBar {
    SCMenuBarController *menuBar = [SCMenuBarController sharedController];
    menuBar.delegate = self;
    [menuBar setVisible:YES];
}

- (void)setupNotifications {
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(scheduleWindowWillClose:)
                                                 name:NSWindowWillCloseNotification object:self.window];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(scheduleDidChange:)
                                                 name:SCScheduleManagerDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(strictifyDidComplete:)
                                                 name:SCScheduleStrictifyDidCompleteNotification
                                               object:nil];

    // Resize is delivered through NSWindowDelegate (also used to guard Save).
    // Observe request to show this window (from test block completion)
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(showWeekScheduleWindowRequested:)
                                                 name:@"SCShowWeekScheduleWindow"
                                               object:nil];

    // Observe wake from sleep to refresh NOW line and status
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(systemDidWake:)
                                                               name:NSWorkspaceDidWakeNotification
                                                             object:nil];

    // The one-second tick keeps an active break countdown accurate. Full data
    // refreshes remain infrequent unless a manager notification arrives.
    self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                         target:self
                                                       selector:@selector(refreshTimerFired:)
                                                       userInfo:nil
                                                        repeats:YES];
    [[NSRunLoop currentRunLoop] addTimer:self.refreshTimer forMode:NSRunLoopCommonModes];
}

- (void)strictifyDidComplete:(NSNotification *)notification {
    NSString *outcome = [notification.userInfo[SCScheduleStrictifyOutcomeKey]
        isKindOfClass:[NSString class]]
        ? notification.userInfo[SCScheduleStrictifyOutcomeKey] : @"failed";
    NSString *operationToken = [notification.userInfo[SCScheduleStrictifyOperationTokenKey]
        isKindOfClass:[NSString class]]
        ? notification.userInfo[SCScheduleStrictifyOperationTokenKey] : nil;
    if ([outcome isEqualToString:@"verified"]) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = @"Current block update was not verified";
        if ([notification.userInfo[@"recurringBundleUpdate"] boolValue]) {
            if ([outcome isEqualToString:@"partial"]) {
                alert.informativeText = @"Fence saved your additions, but couldn’t confirm that every new rule took effect. Reopen the bundle to check its contents.";
            } else if ([notification.userInfo[SCScheduleStrictifyFailedStageKey] isEqual:@"active_apply"]) {
                alert.informativeText = @"Some additions may already be active. Reopen the bundle and try saving the same additions again.";
            } else {
                alert.informativeText = @"Fence could not save these additions to your commitment. Existing restrictions remain in place. Reopen the bundle to try adding them again.";
            }
            [alert addButtonWithTitle:@"OK"];
            [alert runModal];
            return;
        }
        if ([outcome isEqualToString:@"skipped"]) {
            alert.informativeText = @"Fence saved the website or app to the bundle, but could not match that bundle to the active committed schedule. Existing rules remain active; this addition may not be blocked.";
        } else {
            alert.informativeText = @"Fence saved the website or app, but one or more daemon, hosts, firewall, app-monitor, or persistence checks failed. Existing rules remain active; this addition may not be blocked.";
        }
        [alert addButtonWithTitle:@"Retry"];
        [alert addButtonWithTitle:@"OK"];

        void (^completion)(NSModalResponse) = ^(NSModalResponse response) {
            if (response == NSAlertFirstButtonReturn) {
                BOOL retryStarted = operationToken.length > 0
                    ? [[SCScheduleManager sharedManager] retryStrictifyUpdateForOperationToken:operationToken]
                    : [[SCScheduleManager sharedManager] retryLastStrictifyUpdate];
                if (!retryStarted) NSBeep();
            }
        };
        if (self.window.attachedSheet == nil) {
            [alert beginSheetModalForWindow:self.window completionHandler:completion];
        } else {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (self.window.attachedSheet == nil) {
                    [alert beginSheetModalForWindow:self.window completionHandler:completion];
                }
            });
        }
    });
}

- (void)showWeekScheduleWindowRequested:(NSNotification*)note {
    self.currentWeekOffset = 0;
    [[SCTravelTimezoneManager sharedManager] requestTimeZoneRefreshIfNeeded];
    [self.window makeKeyAndOrderFront:nil];
    [self reloadData];
    [self presentRecurringMigrationChoiceIfNeeded];
}

- (void)showWindow:(id)sender {
    self.currentWeekOffset = 0;
    [[SCTravelTimezoneManager sharedManager] requestTimeZoneRefreshIfNeeded];
    [super showWindow:sender];
    [self reloadData];
    [self presentRecurringMigrationChoiceIfNeeded];
}

- (void)windowDidResize:(NSNotification *)note {
    // Update grid view height when window resizes (e.g., fullscreen)
    [self reloadData];
}

- (void)systemDidWake:(NSNotification *)note {
    // Refresh UI after wake from sleep - NOW line position and status may have changed
    dispatch_async(dispatch_get_main_queue(), ^{
        [self reloadData];
        // Force calendar grid to redraw NOW line
        [self.calendarGridView setNeedsDisplay:YES];
    });
}

- (void)refreshTimerFired:(NSTimer *)timer {
    [self updateCommitmentUI];
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    NSCalendar *displayCalendar = [NSCalendar currentCalendar];
    if (self.calendarGridView.displayTimeZone != nil) {
        displayCalendar.timeZone = self.calendarGridView.displayTimeZone;
    }
    NSDateComponents *day = [displayCalendar components:(NSCalendarUnitYear |
                                                          NSCalendarUnitMonth |
                                                          NSCalendarUnitDay)
                                                fromDate:[NSDate date]];
    NSInteger dayKey = day.year * 10000 + day.month * 100 + day.day;
    if (dayKey != self.renderedCalendarDayKey) {
        [self reloadData];
        return;
    }
    NSInteger minute = (NSInteger)(NSDate.date.timeIntervalSince1970 / 60);
    if (manager.hasActiveTimedBreak || self.statusShowsActiveTimedBreak || minute != self.renderedMinute) {
        self.renderedMinute = minute;
        [self updateStatusLabel];
    }
    [self.calendarGridView setNeedsDisplay:YES];
}

#pragma mark - Data

- (void)reloadData {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    self.currentWeekOffset = 0;
    BOOL editingLocked = manager.commitInFlight || manager.hasRecurringCommitment || manager.recurringScheduleMigrationNeedsChoice;
    if (self.scheduleEditBaseline != nil &&
        (!manager.hasRecurringCommitment ||
         ![self.scheduleEditGeneration isEqualToString:manager.recurringCommitmentGeneration])) {
        [self clearScheduleEditState];
    }

    if (kUseCalendarUI) {
        // Build the single recurring schedule dictionary used by both views.
        NSMutableDictionary *scheduleDict = [NSMutableDictionary dictionary];
        for (SCBlockBundle *bundle in manager.bundles) {
            SCWeeklySchedule *schedule = [manager recurringScheduleForBundleID:bundle.bundleID];
            if (schedule) {
                scheduleDict[bundle.bundleID] = schedule;
            }
        }
        if (self.scheduleEditDraft != nil) scheduleDict = self.scheduleEditDraft;

        NSMutableSet *protectedIDs = [NSMutableSet set];
        for (SCBlockBundle *bundle in manager.bundles) {
            if ([manager isBundleProtected:bundle.bundleID]) [protectedIDs addObject:bundle.bundleID];
        }
        self.bundleSidebar.protectedBundleIDs = protectedIDs;
        self.calendarGridView.protectedBundleIDs = protectedIDs;
        self.bundleSidebar.bundles = manager.bundles;
        if (self.focusedBundleID && ![manager bundleWithID:self.focusedBundleID]) self.focusedBundleID = nil;
        self.bundleSidebar.selectedBundleID = self.focusedBundleID;
        self.bundleSidebar.schedules = scheduleDict;
        self.bundleSidebar.isCommitted = editingLocked;
        self.bundleSidebar.saving = manager.commitInFlight || self.scheduleEditSaving;
        [self.bundleSidebar reloadData];

        self.calendarGridView.bundles = manager.bundles;
        self.calendarGridView.schedules = scheduleDict;
        self.calendarGridView.focusedBundleID = self.focusedBundleID;
        self.calendarGridView.isCommitted = editingLocked;
        self.calendarGridView.activeEditBaselineSchedules = self.scheduleEditSaving ? nil : self.scheduleEditBaseline;
        self.calendarGridView.displayTimeZone = manager.hasRecurringCommitment
            ? [NSTimeZone timeZoneWithName:manager.recurringTimeZoneIdentifier] : nil;
        NSCalendar *displayCalendar = [NSCalendar currentCalendar];
        if (self.calendarGridView.displayTimeZone != nil) {
            displayCalendar.timeZone = self.calendarGridView.displayTimeZone;
        }
        NSDateComponents *day = [displayCalendar components:(NSCalendarUnitYear |
                                                              NSCalendarUnitMonth |
                                                              NSCalendarUnitDay)
                                                    fromDate:[NSDate date]];
        self.renderedCalendarDayKey = day.year * 10000 + day.month * 100 + day.day;
        self.calendarGridView.showOnlyRemainingDays = NO;
        self.calendarGridView.weekOffset = 0;
        [self.calendarGridView reloadData];

    } else {
        // Old grid fallback, also backed by the recurring template.
        self.weekGridView.bundles = manager.bundles;
        self.weekGridView.schedules = manager.recurringSchedules;
        self.weekGridView.isCommitted = editingLocked;
        self.weekGridView.showOnlyRemainingDays = NO;
        self.weekGridView.weekOffset = 0;
        [self.weekGridView reloadData];
    }

    // Update status (only for current week)
    [self updateStatusLabel];

    // Update commitment UI
    [self updateCommitmentUI];

    // Update week label

    // Update navigation buttons

    if (!kUseCalendarUI) {
        CGFloat contentHeight = 30 + manager.bundles.count * 60;
        CGFloat viewportHeight = self.gridScrollView.contentSize.height;
        CGFloat gridHeight = MAX(contentHeight, viewportHeight);
        NSRect gridFrame = self.weekGridView.frame;
        gridFrame.size.width = self.gridScrollView.contentSize.width;
        gridFrame.size.height = gridHeight;
        self.weekGridView.frame = gridFrame;
    }

    if (manager.recurringScheduleMigrationNeedsChoice && self.window.isVisible) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentRecurringMigrationChoiceIfNeeded];
        });
    }
}

- (NSDictionary<NSString *, NSNumber *> *)telemetryRenderSnapshot {
    BOOL windowLoaded = self.isWindowLoaded;
    BOOL windowVisible = windowLoaded && self.window.isVisible;
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    NSInteger selectedWeekOffset = 0;
    NSUInteger modelBundleCount = manager.bundles.count;
    NSUInteger modelScheduleCount = manager.recurringSchedules.count;

    BOOL calendarAttached = NO;
    BOOL calendarHasArea = NO;
    BOOL emptyStateVisible = NO;
    NSUInteger renderedBundleCount = 0;
    NSUInteger renderedScheduleCount = 0;
    NSUInteger dayColumnCount = 0;
    NSUInteger expectedAllowBlockCount = 0;
    NSUInteger renderedAllowBlockCount = 0;
    NSUInteger nonzeroAreaAllowBlockCount = 0;
    NSUInteger intersectingAllowBlockCount = 0;
    NSUInteger appearanceValidAllowBlockCount = 0;
    NSUInteger visibleAllowBlockCount = 0;

    if (windowLoaded && kUseCalendarUI && self.calendarGridView != nil) {
        calendarAttached = self.calendarGridView.superview != nil;
        calendarHasArea = NSWidth(self.calendarGridView.bounds) > 1 && NSHeight(self.calendarGridView.bounds) > 1;
        renderedBundleCount = self.calendarGridView.bundles.count;
        renderedScheduleCount = self.calendarGridView.schedules.count;
        dayColumnCount = [self.calendarGridView telemetryDayColumnCount];
        expectedAllowBlockCount = [self.calendarGridView telemetryExpectedAllowBlockCount];
        [self.calendarGridView layoutSubtreeIfNeeded];
        NSDictionary<NSString *, NSNumber *> *visibility =
            [self.calendarGridView telemetryAllowBlockVisibilitySnapshot];
        renderedAllowBlockCount = [visibility[@"rendered_count"] unsignedIntegerValue];
        nonzeroAreaAllowBlockCount = [visibility[@"nonzero_area_count"] unsignedIntegerValue];
        intersectingAllowBlockCount = [visibility[@"intersecting_count"] unsignedIntegerValue];
        appearanceValidAllowBlockCount = [visibility[@"appearance_valid_count"] unsignedIntegerValue];
        visibleAllowBlockCount = [visibility[@"visible_count"] unsignedIntegerValue];
        emptyStateVisible = [self.calendarGridView telemetryEmptyStateVisible];
    } else if (windowLoaded && !kUseCalendarUI && self.weekGridView != nil) {
        calendarAttached = self.weekGridView.superview != nil;
        calendarHasArea = NSWidth(self.weekGridView.bounds) > 1 && NSHeight(self.weekGridView.bounds) > 1;
        renderedBundleCount = self.weekGridView.bundles.count;
        renderedScheduleCount = self.weekGridView.schedules.count;
    }

    BOOL snapshotAvailable = windowLoaded && calendarAttached;
    BOOL bundleCountsMatch = snapshotAvailable && renderedBundleCount == modelBundleCount;
    BOOL scheduleCountsMatch = snapshotAvailable && renderedScheduleCount == modelScheduleCount;
    BOOL allowBlockCountsMatch = snapshotAvailable && renderedAllowBlockCount == expectedAllowBlockCount;
    BOOL blockGeometryCountsMatch = snapshotAvailable &&
        nonzeroAreaAllowBlockCount == expectedAllowBlockCount &&
        intersectingAllowBlockCount == expectedAllowBlockCount;
    BOOL blockAppearanceCountsMatch = snapshotAvailable &&
        appearanceValidAllowBlockCount == expectedAllowBlockCount;
    BOOL visibleAllowBlockCountsMatch = snapshotAvailable &&
        visibleAllowBlockCount == expectedAllowBlockCount;
    BOOL renderObjectsWithoutVisibleBlocks = snapshotAvailable &&
        renderedAllowBlockCount > 0 && visibleAllowBlockCount == 0;
    BOOL emptyDespiteModel = snapshotAvailable &&
        ((modelBundleCount > 0 && renderedBundleCount == 0) ||
         (modelScheduleCount > 0 && renderedScheduleCount == 0) ||
         (expectedAllowBlockCount > 0 && visibleAllowBlockCount == 0));
    BOOL windowOcclusionVisible = windowVisible &&
        (self.window.occlusionState & NSWindowOcclusionStateVisible) != 0;

    return @{
        @"week_window_initialized": @YES,
        @"week_window_loaded": @(windowLoaded),
        @"week_window_visible": @(windowVisible),
        @"ui_snapshot_available": @(snapshotAvailable),
        @"ui_calendar_attached": @(calendarAttached),
        @"ui_calendar_has_area": @(calendarHasArea),
        @"ui_empty_state_visible": @(emptyStateVisible),
        @"ui_bundle_counts_match": @(bundleCountsMatch),
        @"ui_schedule_counts_match": @(scheduleCountsMatch),
        @"ui_allow_block_counts_match": @(allowBlockCountsMatch),
        @"ui_block_geometry_counts_match": @(blockGeometryCountsMatch),
        @"ui_block_appearance_counts_match": @(blockAppearanceCountsMatch),
        @"ui_visible_allow_block_counts_match": @(visibleAllowBlockCountsMatch),
        @"ui_render_objects_without_visible_blocks": @(renderObjectsWithoutVisibleBlocks),
        @"ui_window_occlusion_visible": @(windowOcclusionVisible),
        @"ui_empty_despite_model": @(emptyDespiteModel),
        @"selected_week_offset": @(selectedWeekOffset),
        @"ui_model_bundle_count": @(modelBundleCount),
        @"ui_model_schedule_count": @(modelScheduleCount),
        @"ui_rendered_bundle_count": @(renderedBundleCount),
        @"ui_rendered_schedule_count": @(renderedScheduleCount),
        @"ui_day_column_count": @(dayColumnCount),
        @"ui_expected_allow_block_count": @(expectedAllowBlockCount),
        @"ui_rendered_allow_block_count": @(renderedAllowBlockCount),
        @"ui_nonzero_area_allow_block_count": @(nonzeroAreaAllowBlockCount),
        @"ui_intersecting_allow_block_count": @(intersectingAllowBlockCount),
        @"ui_appearance_valid_allow_block_count": @(appearanceValidAllowBlockCount),
        @"ui_visible_allow_block_count": @(visibleAllowBlockCount),
    };
}

- (void)updateStatusLabel {
    // Clear existing pills
    for (NSView *subview in [self.statusStackView.arrangedSubviews copy]) {
        [self.statusStackView removeArrangedSubview:subview];
        [subview removeFromSuperview];
    }

    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    BOOL hasActiveTimedBreak = manager.hasActiveTimedBreak;
    self.statusShowsActiveTimedBreak = hasActiveTimedBreak;

    if (hasActiveTimedBreak) {
        NSDate *end = manager.activeTimedBreakEndDate;
        NSDate *interruption = [manager protectedHoursInterruptionBefore:end];
        NSInteger remainingSeconds = (NSInteger)ceil(MAX(0, [(interruption ?: end) timeIntervalSinceNow]));
        NSString *message = manager.protectedHoursActiveNow
            ? [NSString stringWithFormat:
                @"Protected Hours are enforcing your schedule. Your break has %ld:%02ld remaining.",
                (long)(remainingSeconds / 60), (long)(remainingSeconds % 60)]
            : [NSString stringWithFormat:
                interruption ? @"Protected Hours interrupt your break in %ld:%02ld." : @"Break ends in %ld:%02ld.",
                (long)(remainingSeconds / 60), (long)(remainingSeconds % 60)];
        NSTextField *breakLabel = [NSTextField labelWithString:message];
        breakLabel.font = [NSFont monospacedDigitSystemFontOfSize:12
                                                          weight:NSFontWeightMedium];
        breakLabel.textColor = manager.protectedHoursActiveNow
            ? NSColor.systemOrangeColor : NSColor.systemGreenColor;
        [self.statusStackView addArrangedSubview:breakLabel];
        return;
    }

    // The recurring commitment record is the enforcement-session lifecycle.
    if (!manager.hasRecurringCommitment) {
        NSString *message = manager.hasUnexpiredLegacyCommitment
            ? @"Your legacy schedule remains enforced until its current commitment expires."
            : @"No active schedule - do you have the courage to commit?";
        NSTextField *uncommittedLabel = [NSTextField labelWithString:message];
        uncommittedLabel.font = [NSFont systemFontOfSize:12];
        uncommittedLabel.textColor = [NSColor secondaryLabelColor];
        [self.statusStackView addArrangedSubview:uncommittedLabel];
        return;
    }

    if (manager.bundles.count == 0) {
        NSTextField *emptyLabel = [NSTextField labelWithString:@"No bundles configured. Add a bundle to get started."];
        emptyLabel.font = [NSFont systemFontOfSize:12];
        emptyLabel.textColor = [NSColor secondaryLabelColor];
        [self.statusStackView addArrangedSubview:emptyLabel];
        return;
    }

    for (SCBlockBundle *bundle in manager.bundles) {
        NSColor *statusColor;
        NSString *statusText = [manager displayStatusForBundle:bundle color:&statusColor];

        // Skip bundles with no recurring schedule.
        if (statusText.length == 0) continue;

        // Create pill container
        NSView *pill = [[NSView alloc] init];
        pill.wantsLayer = YES;
        pill.layer.cornerRadius = 6;

        pill.layer.backgroundColor = [statusColor colorWithAlphaComponent:0.25].CGColor;
        pill.layer.borderColor = [statusColor colorWithAlphaComponent:0.5].CGColor;
        pill.layer.borderWidth = 1.0;

        // Create horizontal stack inside pill
        NSStackView *pillStack = [[NSStackView alloc] init];
        pillStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        pillStack.spacing = 4;
        pillStack.edgeInsets = NSEdgeInsetsMake(4, 8, 4, 8);

        // Bundle color indicator (small circle)
        NSView *colorDot = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 8, 8)];
        colorDot.wantsLayer = YES;
        colorDot.layer.cornerRadius = 4;
        colorDot.layer.backgroundColor = bundle.color.CGColor;
        [colorDot setFrameSize:NSMakeSize(8, 8)];

        // Bundle name
        NSTextField *nameLabel = [NSTextField labelWithString:bundle.name];
        nameLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
        nameLabel.textColor = [NSColor labelColor];

        NSTextField *statusLabel = [NSTextField labelWithString:statusText];
        statusLabel.font = [NSFont systemFontOfSize:11];
        statusLabel.textColor = statusColor;

        [pillStack addArrangedSubview:colorDot];
        [pillStack addArrangedSubview:nameLabel];
        [pillStack addArrangedSubview:statusLabel];

        // Add constraints for the color dot
        [colorDot.widthAnchor constraintEqualToConstant:8].active = YES;
        [colorDot.heightAnchor constraintEqualToConstant:8].active = YES;

        pillStack.translatesAutoresizingMaskIntoConstraints = NO;
        [pill addSubview:pillStack];
        [NSLayoutConstraint activateConstraints:@[
            [pillStack.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor],
            [pillStack.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor],
            [pillStack.topAnchor constraintEqualToAnchor:pill.topAnchor],
            [pillStack.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor]
        ]];

        // Prevent pill from stretching - it should only be as wide as its content
        [pill setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [pill setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

        [self.statusStackView addArrangedSubview:pill];
    }

    // Add a flexible spacer at the end to push pills to the left
    NSView *spacer = [[NSView alloc] init];
    [spacer setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.statusStackView addArrangedSubview:spacer];
}

- (void)updateEmergencyButtonTitle:(NSString *)title {
    NSMutableAttributedString *redTitle = [[NSMutableAttributedString alloc] initWithString:title];
    [redTitle addAttribute:NSForegroundColorAttributeName
                     value:[NSColor systemRedColor]
                     range:NSMakeRange(0, redTitle.length)];
    [redTitle addAttribute:NSFontAttributeName
                     value:[NSFont systemFontOfSize:13]
                     range:NSMakeRange(0, redTitle.length)];
    self.emergencyUnlockButton.attributedTitle = redTitle;
}

- (void)updateTimeZoneNotice {
    // Compare both clocks at one instant. The Mac zone never drives the committed grid.
    NSDate *now = NSDate.date;
    NSTimeZone *zone = self.calendarGridView.displayTimeZone;
    NSTimeZone *mac = NSTimeZone.localTimeZone;
    NSString *city = SCScheduleManager.sharedManager.scheduleZoneNameIfDifferent;
    self.timeZoneNotice.hidden = !city;
    if (self.timeZoneNotice.hidden) return;

    NSDateFormatter *clock = [NSDateFormatter new];
    [clock setLocalizedDateFormatFromTemplate:@"EEEjm"];
    clock.timeZone = zone;
    NSString *scheduleTime = [clock stringFromDate:now];
    clock.timeZone = mac;
    NSString *hint = @"";
    if (SCScheduleManager.sharedManager.recurringCommitmentFollowsLocationTimeZone) {
        SCTravelTimezoneManager *travel = SCTravelTimezoneManager.sharedManager;
        if (travel.failureReason == SCTravelTimezoneFailureReasonPermission) {
            hint = @"  ·  Allow Location Services to update.";
        } else if (travel.status == SCTravelTimezoneStatusUnavailable) {
            hint = @"  ·  Connect to Wi-Fi to update.";
        }
    }
    self.timeZoneNotice.stringValue = [NSString stringWithFormat:@"%@ %@ time (%@)  ·  Mac %@%@",
        self.scheduleEditBaseline ? @"Edits use" : @"Fence uses", city, scheduleTime, [clock stringFromDate:now], hint];
}

- (void)updateCommitmentUI {
    [self updateTimeZoneNotice];
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    BOOL hasRecurringCommitment = manager.hasRecurringCommitment;

    self.extendCommitmentButton.hidden = !hasRecurringCommitment;
    self.extendCommitmentButton.title = self.commitmentExtensionInFlight
        ? @"Extending…" : @"Extend Commitment";
    self.extendCommitmentButton.enabled = hasRecurringCommitment &&
        !self.commitmentExtensionInFlight;

    [self updateEmergencyButtonTitle:@"Emergency Unlock"];
    self.emergencyUnlockButton.enabled =
        hasRecurringCommitment || manager.hasUnexpiredLegacyCommitment;

    NSInteger breakCredits = manager.breakCreditsRemainingToday;
    if (manager.timedBreakMutationInFlight) {
        self.breakButton.title = @"Updating Break…";
        self.breakButton.enabled = NO;
    } else if (manager.hasActiveTimedBreak) {
        NSString *breakAction = manager.protectedHoursActiveNow ? @"End Paused Break" : @"End Break";
        self.breakButton.title = breakAction;
        self.breakButton.enabled = YES;
    } else {
        self.breakButton.title = [NSString stringWithFormat:@"Take Break (%ld)", (long)breakCredits];
        self.breakButton.enabled = manager.canBeginTimedBreak;
    }

    if (manager.commitInFlight) {
        self.commitButton.title = @"Committing…";
        self.commitButton.enabled = NO;
        self.commitmentLabel.stringValue = @"Saving with the Fence helper";
    } else if (hasRecurringCommitment && manager.isRecurringCommitmentLockActive) {
        self.commitButton.title = @"Committed ✓";
        self.commitButton.enabled = NO;
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"EEE, MMM d 'at' h:mm a";
        formatter.timeZone = [NSTimeZone timeZoneWithName:manager.recurringTimeZoneIdentifier] ?:
            NSTimeZone.localTimeZone;
        NSDate *endDate = manager.earliestRecurringEndDate;
        self.commitmentLabel.stringValue = endDate
            ? [NSString stringWithFormat:@"End available %@", [formatter stringFromDate:endDate]]
            : @"Only stricter edits are allowed";
        self.commitmentLabel.textColor = [NSColor secondaryLabelColor];
    } else if (hasRecurringCommitment) {
        self.commitButton.title = @"End Commitment";
        self.commitButton.enabled = !manager.protectedHoursActiveNow;
        self.commitmentLabel.stringValue = manager.protectedHoursActiveNow
            ? @"Protected Hours active"
            : @"Schedule repeats until you end it";
        self.commitmentLabel.textColor = manager.protectedHoursActiveNow
            ? [NSColor systemOrangeColor]
            : [NSColor secondaryLabelColor];
    } else if ([SCBlockUtilities modernBlockIsRunning] && [[SCSettings sharedSettings] boolForKey:@"IsTestBlock"]) {
        self.commitButton.title = @"Commit";
        self.commitButton.enabled = NO;
        self.commitmentLabel.stringValue = @"Stop the test block to commit";
    } else {
        self.commitButton.title = @"Commit";
        self.commitButton.enabled = manager.bundles.count > 0 &&
            !manager.hasUnexpiredLegacyCommitment &&
            !manager.recurringScheduleMigrationNeedsChoice;
        if (manager.recurringScheduleMigrationNeedsChoice) {
            self.commitmentLabel.stringValue = @"Choose a legacy schedule to continue";
        } else if (manager.hasUnexpiredLegacyCommitment) {
            self.commitmentLabel.stringValue = @"Current legacy commitment must finish first";
        } else {
            self.commitmentLabel.stringValue = @"Repeats until explicitly ended";
        }
        self.commitmentLabel.textColor = [NSColor secondaryLabelColor];
    }
    [self updateScheduleEditUI];
}

#pragma mark - Actions

- (BOOL)hasScheduleEditChanges {
    if (self.scheduleEditBaseline == nil) return NO;
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    if ([manager bundlesRequiringAllowAdmissionForSchedules:self.scheduleEditDraft.allValues].count > 0) return YES;
    for (SCBlockBundle *bundle in manager.bundles) {
        if (![manager isBundleProtected:bundle.bundleID] && bundle.enabled && bundle.entries.count &&
            [self.scheduleEditDraft[bundle.bundleID] hasAnyWindows]) return YES;
    }
    return [self hasUnsavedWindowChanges];
}

- (BOOL)hasUnsavedWindowChanges {
    return self.scheduleEditBaseline && ![[SCRecurringScheduleCompiler canonicalDictionariesForSchedules:self.scheduleEditBaseline.allValues]
        isEqual:[SCRecurringScheduleCompiler canonicalDictionariesForSchedules:self.scheduleEditDraft.allValues]];
}

- (void)updateScheduleEditUI {
    BOOL editing = self.scheduleEditBaseline != nil;
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    SCBlockBundle *focused = [self.bundleSidebar bundleForID:self.focusedBundleID];
    self.admissionNotice.stringValue = editing && focused.enabled && focused.entries.count &&
        focused.policy == SCBundlePolicyAllow && ![manager isBundleProtected:focused.bundleID]
        ? @"Joins on Save. Without Allow windows, this bundle is blocked all day." : @"";
    self.titleLabel.stringValue = editing ? @"Edit Schedule" : @"Fence";
    self.editScheduleButton.hidden = !manager.hasRecurringCommitment;
    self.editScheduleButton.title = self.scheduleEditSaving ? @"Saving…" : (editing ? @"Save Changes" : @"Edit Schedule");
    self.editScheduleButton.keyEquivalent = editing ? @"s" : @"";
    self.editScheduleButton.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    self.editScheduleButton.enabled = !self.scheduleEditSaving &&
        !manager.recurringScheduleMigrationNeedsChoice && (!editing || self.hasScheduleEditChanges);
    self.cancelScheduleEditButton.hidden = !editing;
    self.cancelScheduleEditButton.enabled = !self.scheduleEditSaving;
    self.scheduleEditRulesView.hidden = !editing;
    self.statusStackView.hidden = editing;
    self.resetScheduleEditButton.enabled = self.hasScheduleEditChanges && !self.scheduleEditSaving;
    self.settingsButton.enabled = !editing && !manager.commitInFlight;
    // Keep the draft surface focused on editing, as on iOS. Session actions
    // return when Save or Cancel takes the user back to the schedule.
    self.commitButton.hidden = editing;
    self.extendCommitmentButton.hidden = editing || !manager.hasRecurringCommitment;
    self.breakButton.hidden = editing;
    self.emergencyUnlockButton.hidden = editing;
    self.commitmentLabel.hidden = editing;
    self.travelingButton.hidden = editing;
    if (editing) {
        self.commitButton.enabled = NO;
        self.extendCommitmentButton.enabled = NO;
        self.breakButton.enabled = NO;
        self.emergencyUnlockButton.enabled = NO;
    }
}

- (void)clearScheduleEditState {
    self.scheduleEditBaseline = nil;
    self.scheduleEditDraft = nil;
    self.scheduleEditGeneration = nil;
    self.scheduleEditSaving = NO;
    self.calendarGridView.activeEditBaselineSchedules = nil;
    [self.calendarGridView.undoManager removeAllActions];
    [self.calendarGridView clearAllSelections];
}

- (void)editScheduleClicked:(id)sender {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    if (self.scheduleEditSaving || !manager.hasRecurringCommitment || manager.recurringScheduleMigrationNeedsChoice) return;
    if (self.scheduleEditBaseline == nil) {
        if (manager.recurringCommitmentFollowsLocationTimeZone) {
            [SCTravelTimezoneManager.sharedManager requestTimeZoneRefreshIfNeeded];
        }
        NSMutableDictionary *baseline = [NSMutableDictionary dictionary];
        NSMutableDictionary *draft = [NSMutableDictionary dictionary];
        for (SCWeeklySchedule *schedule in manager.recurringSchedules) {
            baseline[schedule.bundleID] = [schedule copy];
            draft[schedule.bundleID] = [schedule copy];
        }
        self.scheduleEditBaseline = baseline;
        self.scheduleEditDraft = draft;
        self.scheduleEditGeneration = manager.recurringCommitmentGeneration;
        [self.calendarGridView.undoManager removeAllActions];
        [self reloadData];
        return;
    }
    if (self.hasScheduleEditChanges) [self confirmScheduleEdit:nil];
}

- (void)confirmScheduleEdit:(nullable NSArray<NSString *> *)acknowledged {
    SCScheduleManager *manager = SCScheduleManager.sharedManager;
    NSMutableArray<NSString *> *warnings = [NSMutableArray array];
    BOOL joining = NO;
    BOOL onBreak = manager.hasActiveTimedBreak && !manager.protectedHoursActiveNow;
    NSSet *currentTargets = [NSSet setWithArray:manager.displayedBlocklist];
    NSCalendar *calendar = NSCalendar.currentCalendar;
    calendar.timeZone = self.calendarGridView.displayTimeZone ?: NSTimeZone.localTimeZone;
    NSDate *now = NSDate.date;
    for (SCBlockBundle *bundle in manager.bundles) {
        if (!bundle.enabled || !bundle.entries.count) continue;
        SCWeeklySchedule *draft = self.scheduleEditDraft[bundle.bundleID];
        BOOL isNew = ![manager isBundleProtected:bundle.bundleID];
        BOOL allow = bundle.policy == SCBundlePolicyAllow;
        BOOL blocksNow = [draft isAllowedAtDate:now calendar:calendar] != allow;
        if (isNew && allow) {
            joining = YES;
            [warnings addObject:[NSString stringWithFormat:@"%@ will be blocked %@.", bundle.name,
                draft.hasAnyWindows ? @"outside its Allow windows" : @"all week because it has no Allow windows"]];
        } else if (isNew && draft.hasAnyWindows &&
                   [draft.toDictionary isEqual:self.scheduleEditBaseline[bundle.bundleID].toDictionary]) {
            joining = YES;
            [warnings addObject:[NSString stringWithFormat:
                @"%@ will start blocking during its existing windows.", bundle.name]];
        }
        if (!onBreak && blocksNow && bundle.appEntryCount &&
            ![[NSSet setWithArray:bundle.appEntries] isSubsetOfSet:currentTargets]) {
            joining |= isNew;
            [warnings addObject:[NSString stringWithFormat:
                @"Saving can immediately force-quit apps from “%@” in %@. Save open work first.", bundle.name, manager.appBlockingScope]];
        }
    }
    if (warnings.count && ![warnings isEqualToArray:acknowledged]) {
        NSAlert *alert = [NSAlert new];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = joining ? @"Add these bundles to this session?" : @"Start blocking apps now?";
        alert.informativeText = [warnings componentsJoinedByString:@"\n"];
        if (joining) alert.informativeText = [alert.informativeText stringByAppendingString:
            @"\n\nThe deadline stays the same. You can add items, but can’t remove them, delete these bundles or change their settings."];
        NSTextField *review = [NSTextField wrappingLabelWithString:@"Review these restrictions before saving."];
        review.textColor = [NSColor.systemRedColor colorWithAlphaComponent:0.92];
        review.frame = NSMakeRect(0, 0, 360, 28);
        alert.accessoryView = review;
        [alert addButtonWithTitle:joining ? @"Save and Join" : @"Save and Block"];
        [alert addButtonWithTitle:@"Cancel"];
        [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
            // A new app block can become immediate while this sheet is open.
            if (response == NSAlertFirstButtonReturn) [self confirmScheduleEdit:warnings];
        }];
        return;
    }
    [self saveScheduleEdit];
}

- (void)saveScheduleEdit {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    if (self.scheduleEditSaving || !self.scheduleEditBaseline) return;
    self.scheduleEditSaving = YES;
    self.calendarGridView.activeEditBaselineSchedules = nil;
    [self updateScheduleEditUI];
    [manager updateRecurringSchedules:self.scheduleEditDraft.allValues completion:^(BOOL updated, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.scheduleEditSaving = NO;
            if (updated || [error.userInfo[@"store_persisted"] boolValue]) [self clearScheduleEditState];
            [self reloadData];
            if (!updated || error != nil) {
                NSAlert *alert = [NSAlert new];
                alert.messageText = (updated || [error.userInfo[@"store_persisted"] boolValue])
                    ? @"Schedule saved, but the update wasn’t fully verified"
                    : @"Schedule changes were not saved";
                alert.informativeText = error.localizedDescription ?: @"Your existing commitment remains in place.";
                [alert addButtonWithTitle:@"OK"];
                [alert beginSheetModalForWindow:self.window completionHandler:nil];
            }
        });
    }];
}

- (void)cancelScheduleEdit:(id)sender {
    if (self.scheduleEditSaving) return;
    [self clearScheduleEditState];
    [self reloadData];
}

- (void)scheduleWindowWillClose:(NSNotification *)notification {
    if (!self.scheduleEditSaving) [self clearScheduleEditState];
}

- (BOOL)saveInProgress {
    SCScheduleManager *manager = SCScheduleManager.sharedManager;
    return self.scheduleEditSaving || manager.commitInFlight || manager.pendingBundleSaves > 0;
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
    // Keep the save result attached to its editor while the helper replies.
    if (self.saveInProgress) {
        NSBeep();
        return NO;
    }
    return ![self confirmDiscardIfNeeded:^(BOOL discard) {
        if (discard) [sender close];
    }];
}

- (BOOL)confirmDiscardIfNeeded:(void (^)(BOOL))completion {
    NSWindow *parent = self.window;
    BOOL editorChanged = NO;
    while (parent.attachedSheet) {
        parent = parent.attachedSheet;
        id editor = parent.windowController;
        if ([editor conformsToProtocol:@protocol(SCEditorDraft)] && [editor hasUnsavedChanges]) editorChanged = YES;
    }
    BOOL saving = self.saveInProgress;
    if (!saving && !editorChanged && ![self hasUnsavedWindowChanges]) return NO;
    NSAlert *alert = [NSAlert new];
    alert.messageText = saving ? @"Quit before saving finishes?" :
        (editorChanged ? @"Discard all unsaved changes?" : @"Discard your schedule changes?");
    alert.informativeText = saving
        ? @"Unsaved edits may be lost. Changes already received by the helper can still take effect."
        : @"Your changes haven’t been saved. Keep editing to review or save them.";
    [alert addButtonWithTitle:saving ? @"Keep Saving" : @"Keep Editing"];
    [alert addButtonWithTitle:saving ? @"Quit Anyway" : @"Discard Changes"];
    [alert beginSheetModalForWindow:parent completionHandler:^(NSModalResponse response) {
        completion(response == NSAlertSecondButtonReturn);
    }];
    return YES;
}

- (void)resetScheduleEdit:(id)sender {
    if (!self.hasScheduleEditChanges || self.scheduleEditSaving) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Reset your edits?";
    alert.informativeText = @"Restore the schedule you started editing. Your saved commitment will not change.";
    [alert addButtonWithTitle:@"Reset"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn || self.scheduleEditBaseline == nil) return;
        NSMutableDictionary *draft = [NSMutableDictionary dictionary];
        for (NSString *bundleID in self.scheduleEditBaseline) draft[bundleID] = [self.scheduleEditBaseline[bundleID] copy];
        self.scheduleEditDraft = draft;
        [self.calendarGridView.undoManager removeAllActions];
        [self.calendarGridView clearAllSelections];
        [self reloadData];
    }];
}

- (void)showScheduleEditRules:(id)sender {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Stricter edits only";
    alert.informativeText = @"Your commitment is active. You can only make changes that increase blocking.\n\nAllow windows · dashed border\nDrag an edge inward to shorten a window, or select it and press Delete. You can’t move windows or add allowed time. Removing the last window blocks that bundle all day.\n\nBlock windows · solid border\nExpand windows or add blocked time. Existing blocked minutes must remain blocked.\n\nNew bundles\nSet their first timetable freely. Save adds them to this session without changing its deadline. Allow bundles without windows become blocked all week.\n\nYour original schedule\nFaint outlines show where you started. Reset restores this draft; Cancel discards it. Changes take effect only when you save.";
    [alert addButtonWithTitle:@"Got it"];
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)presentRecurringMigrationChoiceIfNeeded {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    if (!manager.recurringScheduleMigrationNeedsChoice ||
        self.migrationChoiceAlertPresented ||
        self.migrationChoiceDeferred ||
        !self.window.isVisible ||
        self.window.attachedSheet != nil) {
        return;
    }

    self.migrationChoiceAlertPresented = YES;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Choose Your Recurring Schedule";
    alert.informativeText = @"Fence found different schedules for this week and next week. Choose which one should become the seven-day schedule that repeats every week.";
    [alert addButtonWithTitle:@"Use This Week"];
    [alert addButtonWithTitle:@"Use Next Week"];
    [alert addButtonWithTitle:@"Not Now"];

    __weak typeof(self) weakSelf = self;
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        typeof(self) strongSelf = weakSelf;
        if (strongSelf == nil) return;
        strongSelf.migrationChoiceAlertPresented = NO;

        if (response == NSAlertFirstButtonReturn) {
            [manager resolveRecurringScheduleMigrationUsingNextWeek:NO];
        } else if (response == NSAlertSecondButtonReturn) {
            [manager resolveRecurringScheduleMigrationUsingNextWeek:YES];
        } else {
            strongSelf.migrationChoiceDeferred = YES;
        }
        [strongSelf reloadData];
    }];
}

- (void)addBundleClicked:(id)sender {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    if (self.scheduleEditSaving || manager.recurringScheduleMigrationNeedsChoice) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Schedule Locked";
        alert.informativeText = manager.recurringScheduleMigrationNeedsChoice
            ? @"Choose which legacy schedule should repeat before editing bundles."
            : @"Wait for your schedule changes to finish saving.";
        [alert runModal];
        return;
    }

    self.bundleEditorController = [[SCBundleEditorController alloc] initForNewBundle];
    self.bundleEditorController.delegate = self;
    self.bundleEditorController.isCommitted = NO;
    [self.bundleEditorController beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)travelingButtonClicked:(id)sender {
    [SCTimezoneInfoWindowController showAsSheetForWindow:self.window];
}

- (void)commitClicked:(id)sender {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];

    if (manager.hasRecurringCommitment) {
        if (manager.isRecurringCommitmentLockActive || manager.protectedHoursActiveNow) return;
        [self endRecurringCommitment];
        return;
    }

    if (manager.recurringScheduleMigrationNeedsChoice) {
        self.migrationChoiceDeferred = NO;
        [self presentRecurringMigrationChoiceIfNeeded];
        return;
    }

    if (manager.hasUnexpiredLegacyCommitment) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Legacy Commitment Still Active";
        alert.informativeText = @"Your current legacy commitment must finish before you can start a recurring commitment.";
        [alert runModal];
        return;
    }

    if (manager.bundles.count == 0) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"No Bundles";
        alert.informativeText = @"Please add at least one bundle before committing.";
        [alert runModal];
        return;
    }

    // Preserve the existing license gate for starting a commitment.
    if (![[SCLicenseManager sharedManager] canCommit]) {
        [self showLicenseModalWithCompletion:^{
            // License now valid, show the confirmation dialog
            [self showCommitConfirmationDialog];
        }];
        return;
    }

    // Trial still valid or license valid - show confirmation dialog
    [self showCommitConfirmationDialog];
}

- (void)extendCommitmentClicked:(id)sender {
    #pragma unused(sender)
    [self presentExtendCommitmentSheet];
}

- (void)presentExtendCommitmentSheet {
    if (self.window.attachedSheet != nil) {
        [self.window makeKeyAndOrderFront:nil];
        return;
    }
    [self presentExtensionForDays:1];
}

- (void)presentExtensionForDays:(NSInteger)selectedDays {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    if (!manager.hasRecurringCommitment || self.commitmentExtensionInFlight) return;
    NSDate *now = [NSDate date];
    NSDate *base = [manager.recurringCommitmentLockEndDate compare:now] == NSOrderedDescending
        ? manager.recurringCommitmentLockEndDate : now;
    NSCalendar *calendar = [[NSCalendar alloc]
        initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    calendar.timeZone = [NSTimeZone timeZoneWithName:manager.recurringTimeZoneIdentifier] ?:
        NSTimeZone.localTimeZone;
    NSDate *maximum = [calendar dateByAddingUnit:NSCalendarUnitDay value:14 toDate:now options:0];
    NSInteger maximumDays = 0;
    for (NSInteger days = 1; days <= 7; days++) {
        NSDate *candidate = [calendar dateByAddingUnit:NSCalendarUnitDay value:days toDate:base options:0];
        if (candidate != nil && [candidate compare:maximum] != NSOrderedDescending) maximumDays = days;
    }
    if (maximumDays == 0) {
        NSAlert *limitAlert = [[NSAlert alloc] init];
        limitAlert.messageText = @"Maximum Commitment Reached";
        limitAlert.informativeText = @"The commitment is already locked for the maximum 14 days from today.";
        [limitAlert beginSheetModalForWindow:self.window completionHandler:nil];
        return;
    }

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Extend Commitment";
    BOOL warnedAboutBreak = manager.hasActiveTimedBreak;
    alert.informativeText = warnedAboutBreak
        ? @"Extending ends your current break immediately. Blocking resumes and the break credit won’t be refunded."
        : @"Choose how many days to add. Your weekly schedule will still repeat until you explicitly end the commitment.";
    NSPopUpButton *durationPopUp = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 140, 26)
                                                              pullsDown:NO];
    for (NSInteger days = 1; days <= maximumDays; days++) {
        [durationPopUp addItemWithTitle:[NSString stringWithFormat:@"%ld day%@", (long)days,
                                          days == 1 ? @"" : @"s"]];
    }
    [durationPopUp selectItemAtIndex:MIN(selectedDays, maximumDays) - 1];
    alert.accessoryView = durationPopUp;
    [alert addButtonWithTitle:@"Extend"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse returnCode) {
        if (returnCode != NSAlertFirstButtonReturn) return;
        NSInteger days = durationPopUp.indexOfSelectedItem + 1;
        if (manager.timedBreakMutationInFlight) {
            [self showCalendarWarningWithMessage:@"Your break is updating. Try Extend again in a moment."];
            return;
        }
        if (!warnedAboutBreak && manager.hasActiveTimedBreak) {
            [self presentExtensionForDays:days];
            return;
        }
        self.commitmentExtensionInFlight = YES;
        self.extendCommitmentButton.title = @"Extending…";
        self.extendCommitmentButton.enabled = NO;
        [manager extendRecurringCommitmentByDays:days completion:^(BOOL extended, NSError *error) {
            self.commitmentExtensionInFlight = NO;
            [self reloadData];
            [self.window makeKeyAndOrderFront:nil];
            [NSApp activateIgnoringOtherApps:YES];
            if (extended && !error) return;
            NSAlert *failureAlert = [[NSAlert alloc] init];
            failureAlert.messageText = extended ? @"Commitment extended, blocking not confirmed" : @"Commitment Was Not Extended";
            failureAlert.informativeText = extended
                ? @"The new deadline is saved. Fence couldn’t verify the current block and will check again automatically."
                : (error.localizedDescription ?: @"Fence could not extend the commitment.");
            failureAlert.alertStyle = NSAlertStyleCritical;
            [failureAlert beginSheetModalForWindow:self.window completionHandler:nil];
        }];
    }];
}

static NSString *SCConfirmedCommitZone(SCTravelTimezoneManager *travel) {
    if (!travel.isEnabled) return NSTimeZone.localTimeZone.name;
    return travel.status == SCTravelTimezoneStatusReady ? travel.lastResolvedTimeZoneIdentifier : nil;
}

- (void)showCommitConfirmationDialog {
    [self confirmCommitmentForDays:3 startingZone:nil];
}

- (void)confirmCommitmentForDays:(NSInteger)selectedDays startingZone:(NSString *)selectedZone {
    SCScheduleManager *manager = SCScheduleManager.sharedManager;
    SCTravelTimezoneManager *travelManager = SCTravelTimezoneManager.sharedManager;
    BOOL followsLocationTimeZoneForCommit = travelManager.isEnabled;
    if (followsLocationTimeZoneForCommit && !SCConfirmedCommitZone(travelManager)) {
        [travelManager requestTimeZoneRefreshIfNeeded];
    }
    NSString *commitTimeZoneIdentifier = SCConfirmedCommitZone(travelManager);

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Start Recurring Commitment?";

    NSMutableArray<NSString *> *participatingNames = [NSMutableArray array];
    NSMutableArray<NSString *> *bundlesWithNoAllowBlocks = [NSMutableArray array];
    BOOL includesApps = NO;
    for (SCBlockBundle *bundle in manager.bundles) {
        if (!bundle.enabled || !bundle.entries.count) continue;
        SCWeeklySchedule *schedule = [manager recurringScheduleForBundleID:bundle.bundleID];
        if (bundle.policy == SCBundlePolicyBlock && !schedule.hasAnyWindows) continue;
        [participatingNames addObject:bundle.name];
        if (bundle.appEntryCount) includesApps = YES;
        if (bundle.policy == SCBundlePolicyAllow && !schedule.hasAnyWindows) {
            [bundlesWithNoAllowBlocks addObject:bundle.name];
        }
    }

    if (participatingNames.count == 1 && manager.bundles.count > 1) {
        NSString *name = participatingNames.firstObject;
        if (name.length > 32) {
            NSRange prefix = [name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 31)];
            name = [[name substringWithRange:prefix] stringByAppendingString:@"…"];
        }
        alert.messageText = [NSString stringWithFormat:@"Commit only to “%@”?", name];
    } else if (participatingNames.count == 2) {
        alert.messageText = participatingNames[0].length + participatingNames[1].length <= 32
            ? [NSString stringWithFormat:@"Commit to “%@” and “%@”?", participatingNames[0], participatingNames[1]]
            : @"Commit to both bundles?";
    } else if (participatingNames.count > 2) {
        alert.messageText = [NSString stringWithFormat:@"Commit to all %lu bundles?", (unsigned long)participatingNames.count];
    }

    NSString *timezoneSummary = nil;
    if (!commitTimeZoneIdentifier) {
        timezoneSummary = @"Fence can’t confirm your location. Choose a starting time zone below. Keep Fence open for travel updates.";
    } else if (followsLocationTimeZoneForCommit) {
        timezoneSummary = [NSString stringWithFormat:
            @"Fence uses %@ until it confirms a new time zone. Keep Fence open for travel updates.", commitTimeZoneIdentifier];
    } else {
        timezoneSummary = [NSString stringWithFormat:
            @"Your schedule will stay on %@, including when you travel.",
            commitTimeZoneIdentifier ?: @"your current timezone"];
    }
    alert.informativeText = [NSString stringWithFormat:
        @"Your seven-day schedule repeats until you explicitly end the commitment. During the commitment, only changes that increase blocking are allowed. You can end it after the selected period, outside Protected Hours. %@",
        timezoneSummary];
    BOOL allUsers = manager.blockAppsForAllUsers;
    if (includesApps) {
        alert.informativeText = [alert.informativeText stringByAppendingFormat:
            @"\n\nFence can force-quit blocked apps in %@. Save open work first. Change this in Settings → Protection before committing.",
            manager.appBlockingScope];
    }

    CGFloat accessoryHeight = (bundlesWithNoAllowBlocks.count > 0 ? 78 : 30) + (commitTimeZoneIdentifier ? 0 : 32);
    NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, accessoryHeight)];
    NSTextField *durationLabel = [NSTextField labelWithString:@"Minimum lock:"];
    durationLabel.frame = NSMakeRect(0, accessoryHeight - 24, 130, 20);
    [accessory addSubview:durationLabel];

    NSPopUpButton *durationPopUp = [[NSPopUpButton alloc]
        initWithFrame:NSMakeRect(135, accessoryHeight - 28, 130, 26)
        pullsDown:NO];
    for (NSInteger dayCount = 1; dayCount <= 7; dayCount++) {
        [durationPopUp addItemWithTitle:[NSString stringWithFormat:@"%ld day%@",
                                         (long)dayCount,
                                         dayCount == 1 ? @"" : @"s"]];
    }
    [durationPopUp selectItemAtIndex:selectedDays - 1];
    [accessory addSubview:durationPopUp];

    // Only a new commitment can use a manual starting zone. Never write it to the location cache.
    NSPopUpButton *zonePicker = nil;
    if (!commitTimeZoneIdentifier) {
        NSString *suggestion = selectedZone ?: travelManager.timeZoneIdentifierForCommit ?:
            travelManager.lastTrustedTimeZoneIdentifier ?: NSTimeZone.localTimeZone.name;
        NSTextField *label = [NSTextField labelWithString:@"Starting time zone"];
        label.frame = NSMakeRect(0, accessoryHeight - 56, 130, 20);
        [accessory addSubview:label];
        zonePicker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(135, accessoryHeight - 60, 225, 26) pullsDown:NO];
        zonePicker.accessibilityLabel = label.stringValue;
        [zonePicker addItemsWithTitles:NSTimeZone.knownTimeZoneNames];
        if (![zonePicker itemWithTitle:suggestion]) [zonePicker addItemWithTitle:suggestion];
        [zonePicker selectItemWithTitle:suggestion];
        [accessory addSubview:zonePicker];
    }

    if (bundlesWithNoAllowBlocks.count > 0) {
        NSString *bundleList = [bundlesWithNoAllowBlocks componentsJoinedByString:@", "];
        NSString *warningText = [NSString stringWithFormat:@"Warning: %@ will always be blocked because no allow windows are scheduled.", bundleList];
        NSTextField *warningLabel = [NSTextField wrappingLabelWithString:warningText];
        warningLabel.textColor = [NSColor systemRedColor];
        warningLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
        warningLabel.frame = NSMakeRect(0, 0, 360, 42);
        [accessory addSubview:warningLabel];
    }
    alert.accessoryView = accessory;

    [alert addButtonWithTitle:@"Commit"];
    [alert addButtonWithTitle:@"Cancel"];

    // Setup Cmd+Q monitor so user can quit during alert
    [self setupCmdQMonitor];

    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse returnCode) {
        [self removeCmdQMonitor];

        if (returnCode == NSAlertFirstButtonReturn) {
            SCTravelTimezoneManager *currentTravelManager = [SCTravelTimezoneManager sharedManager];
            BOOL followsLocationTimeZone = currentTravelManager.isEnabled;
            NSString *currentCandidate = SCConfirmedCommitZone(currentTravelManager);
            NSString *timeZoneIdentifier = zonePicker.titleOfSelectedItem ?: commitTimeZoneIdentifier;
            NSInteger days = durationPopUp.indexOfSelectedItem + 1;
            if (followsLocationTimeZone != followsLocationTimeZoneForCommit || allUsers != manager.blockAppsForAllUsers ||
                ((!zonePicker || currentCandidate) && ![currentCandidate isEqual:timeZoneIdentifier])) {
                [self confirmCommitmentForDays:days startingZone:timeZoneIdentifier];
                return;
            }
            __weak typeof(self) weakSelf = self;
            [manager commitRecurringScheduleForDays:days
                                  timeZoneIdentifier:timeZoneIdentifier
                             followsLocationTimeZone:followsLocationTimeZone
                                         completion:^(BOOL verified, NSError *error) {
                typeof(self) strongSelf = weakSelf;
                if (strongSelf == nil) return;

                if (manager.hasRecurringCommitment) {
                    [strongSelf.calendarGridView.undoManager removeAllActions];
                    [currentTravelManager applyResolvedTimeZoneIfNeeded];
                }
                [strongSelf reloadData];
                [strongSelf.window makeKeyAndOrderFront:nil];
                [NSApp activateIgnoringOtherApps:YES];
                if (verified || [SCMiscUtilities errorIsAuthCanceled:error]) return;

                BOOL rootStorePersisted = manager.hasRecurringCommitment;
                NSAlert *failureAlert = [[NSAlert alloc] init];
                failureAlert.messageText = rootStorePersisted
                    ? @"Schedule Saved; Verification Incomplete"
                    : @"Schedule Was Not Committed";
                failureAlert.informativeText = rootStorePersisted
                    ? (error.localizedDescription ?: @"Fence saved the recurring commitment, but immediate enforcement verification did not finish. The daemon will continue retrying.")
                    : (error.localizedDescription ?: @"Fence could not verify the recurring commitment. Your schedule remains editable and existing active blocks are unchanged.");
                failureAlert.alertStyle = NSAlertStyleCritical;
                [failureAlert beginSheetModalForWindow:strongSelf.window completionHandler:nil];
            }];
        }
    }];
}

- (void)endRecurringCommitment {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    self.commitButton.title = @"Ending…";
    self.commitButton.enabled = NO;
    [manager endExpiredRecurringCommitmentWithCompletion:^(BOOL ended, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self reloadData];
            [self.window makeKeyAndOrderFront:nil];
            [NSApp activateIgnoringOtherApps:YES];
            if ((ended && !error) || [SCMiscUtilities errorIsAuthCanceled:error]) return;

            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = ended ? @"Commitment ended, but blocking may still be active" : @"Commitment Was Not Ended";
            alert.informativeText = ended
                ? @"Fence couldn’t confirm that your apps and sites were unblocked. It will check again automatically."
                : (error.localizedDescription ?: @"Fence could not end the recurring commitment.");
            alert.alertStyle = NSAlertStyleCritical;
            [alert beginSheetModalForWindow:self.window completionHandler:nil];
        });
    }];
}

- (void)breakButtonClicked:(id)sender {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    if (manager.timedBreakMutationInFlight) return;
    if (manager.hasActiveTimedBreak) {
        self.breakButton.title = @"Ending Break…";
        self.breakButton.enabled = NO;
        [manager endTimedBreakWithCompletion:^(BOOL ended, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self reloadData];
                if ((ended && !error) || [SCMiscUtilities errorIsAuthCanceled:error]) return;

                NSAlert *alert = [[NSAlert alloc] init];
                alert.messageText = ended ? @"Blocking not confirmed" : @"Break Was Not Ended";
                alert.informativeText = error.localizedDescription ?: @"Fence could not end the active break.";
                alert.alertStyle = NSAlertStyleCritical;
                [alert beginSheetModalForWindow:self.window completionHandler:nil];
            });
        }];
        return;
    }

    if (!manager.canBeginTimedBreak) {
        return;
    }

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Take a Break";
    alert.informativeText = @"Each break uses one credit, even if you end it early or Protected Hours interrupt it.";
    for (NSNumber *minutes in @[@5, @15, @30]) {
        [alert addButtonWithTitle:[manager breakOptionForMinutes:minutes.integerValue]];
    }
    [alert addButtonWithTitle:@"Cancel"];

    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        NSInteger minutes = 0;
        if (response == NSAlertFirstButtonReturn) minutes = 5;
        else if (response == NSAlertSecondButtonReturn) minutes = 15;
        else if (response == NSAlertThirdButtonReturn) minutes = 30;
        if (minutes == 0 || !manager.canBeginTimedBreak) {
            [self reloadData];
            return;
        }
        // Protected Hours may have moved into the selected break while the sheet was open.
        NSString *shownOption = alert.buttons[response - NSAlertFirstButtonReturn].title;
        if (![shownOption isEqualToString:[manager breakOptionForMinutes:minutes]]) {
            [self breakButtonClicked:nil];
            return;
        }

        self.breakButton.title = @"Starting Break…";
        self.breakButton.enabled = NO;
        [manager beginTimedBreakForMinutes:minutes completion:^(BOOL started, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self reloadData];
                if (started || [SCMiscUtilities errorIsAuthCanceled:error]) return;

                NSAlert *failureAlert = [[NSAlert alloc] init];
                failureAlert.messageText = @"Break Did Not Start";
                failureAlert.informativeText = error.localizedDescription ?: @"Fence could not start the timed break.";
                failureAlert.alertStyle = NSAlertStyleCritical;
                [failureAlert beginSheetModalForWindow:self.window completionHandler:nil];
            });
        }];
    }];
}

#pragma mark - Cmd+Q Monitor for Alert Sheets

- (void)setupCmdQMonitor {
    if (self.cmdQMonitor) return;  // Already set up

    __weak typeof(self) weakSelf = self;
    self.cmdQMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                             handler:^NSEvent *(NSEvent *event) {
        NSEventModifierFlags flags = [event modifierFlags];
        NSString *chars = [[event charactersIgnoringModifiers] lowercaseString];

        BOOL cmdPressed = (flags & NSEventModifierFlagCommand) != 0;
        BOOL shiftPressed = (flags & NSEventModifierFlagShift) != 0;

        // Cmd+Q = Quit (close sheet first, then terminate)
        if (cmdPressed && !shiftPressed && [chars isEqualToString:@"q"]) {
            typeof(self) strongSelf = weakSelf;
            if (strongSelf && strongSelf.window.attachedSheet) {
                [strongSelf.window endSheet:strongSelf.window.attachedSheet];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSApp terminate:nil];
            });
            return nil;  // Consume the event
        }
        return event;
    }];
}

- (void)removeCmdQMonitor {
    if (self.cmdQMonitor) {
        [NSEvent removeMonitor:self.cmdQMonitor];
        self.cmdQMonitor = nil;
    }
}

#pragma mark - License

- (void)showLicenseModalWithCompletion:(void(^)(void))completion {
    self.licenseWindowController = [[SCLicenseWindowController alloc] init];
    self.licenseWindowController.onLicenseActivated = ^{
        self.licenseWindowController = nil;
        if (completion) {
            completion();
        }
    };
    self.licenseWindowController.onCancel = ^{
        self.licenseWindowController = nil;
        // User cancelled - they can't proceed without a license
    };
    [self.licenseWindowController beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)emergencyUnlockClicked:(id)sender {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];

    if (self.emergencyExitWindowController != nil) {
        [self.emergencyExitWindowController.window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        return;
    }

    if (!manager.hasRecurringCommitment && !manager.hasUnexpiredLegacyCommitment) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"No Active Commitment";
        alert.informativeText = @"Emergency Exit is available while a recurring or legacy commitment is active.";
        [alert runModal];
        return;
    }

    // Confirmation dialog
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Begin Emergency Exit?";
    alert.informativeText = [NSString stringWithFormat:
        @"This starts a %ld-minute attention check. Fence must remain full screen, foreground, and focused for the entire timer. "
        @"One surprise prompt must be confirmed within three seconds or the timer restarts.\n\n"
        @"Emergency Unlock ends commitments and removes blocks for every account on this Mac. It requires administrator approval.",
        (long)manager.emergencyUnlockWaitMinutes];
    alert.alertStyle = NSAlertStyleWarning;
    [alert addButtonWithTitle:@"Begin"];
    [alert addButtonWithTitle:@"Cancel"];

    // Setup Cmd+Q monitor so user can quit during alert
    [self setupCmdQMonitor];

    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse returnCode) {
        [self removeCmdQMonitor];

        if (returnCode == NSAlertFirstButtonReturn) {
            __weak typeof(self) weakSelf = self;
            self.emergencyExitWindowController = [[SCEmergencyExitWindowController alloc]
                initWithCompletionHandler:^{
                    typeof(self) strongSelf = weakSelf;
                    if (strongSelf == nil) return;
                    strongSelf.emergencyExitWindowController = nil;
                    [strongSelf.window makeKeyAndOrderFront:nil];
                    [NSApp activateIgnoringOtherApps:YES];
                    [strongSelf performEmergencyUnlock];
                }
                cancellationHandler:^{
                    typeof(self) strongSelf = weakSelf;
                    if (strongSelf == nil) return;
                    strongSelf.emergencyExitWindowController = nil;
                    [strongSelf.window makeKeyAndOrderFront:nil];
                    [NSApp activateIgnoringOtherApps:YES];
                }];
            [self.emergencyExitWindowController begin];
        }
    }];
}

- (void)performEmergencyUnlock {
    NSDate *startedAt = [NSDate date];

    // Get path to emergency.sh in the app bundle or project directory
    NSString *scriptPath = [[NSBundle mainBundle] pathForResource:@"emergency" ofType:@"sh"];

    // Fallback: check project directory (for development)
    if (!scriptPath) {
        NSString *projectPath = [[[NSBundle mainBundle] bundlePath] stringByDeletingLastPathComponent];
        scriptPath = [projectPath stringByAppendingPathComponent:@"emergency.sh"];
        if (![[NSFileManager defaultManager] fileExistsAtPath:scriptPath]) {
            // Try one more level up (in case we're in build/Release)
            projectPath = [[projectPath stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
            scriptPath = [projectPath stringByAppendingPathComponent:@"emergency.sh"];
        }
    }

    if (![[NSFileManager defaultManager] fileExistsAtPath:scriptPath]) {
        SCEmitEmergencyUnlockResult(@"script_error",
                                    NO, NO, NO, startedAt, @(ENOENT));
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Script Not Found";
        alert.informativeText = @"Could not find emergency.sh script.";
        alert.alertStyle = NSAlertStyleCritical;
        [alert runModal];
        return;
    }

    // Run script with admin privileges using AppleScript
    NSString *appleScriptSource = [NSString stringWithFormat:
        @"do shell script \"/bin/bash '%@'\" with administrator privileges", scriptPath];

    NSDictionary *errorInfo = nil;
    NSAppleScript *appleScript = [[NSAppleScript alloc] initWithSource:appleScriptSource];
    NSAppleEventDescriptor *result = [appleScript executeAndReturnError:&errorInfo];

    if (!result && errorInfo) {
        // User cancelled or error occurred
        NSNumber *errorNumber = errorInfo[NSAppleScriptErrorNumber];
        if (errorNumber && [errorNumber integerValue] == -128) {
            // User cancelled - don't show error, don't use credit
            return;
        }

        SCEmitEmergencyUnlockResult(@"script_error",
                                    NO, NO, NO, startedAt,
                                    [errorNumber isKindOfClass:[NSNumber class]] ? errorNumber : @(-1));

        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Emergency Unlock Failed";
        alert.informativeText = [NSString stringWithFormat:@"Error: %@",
            errorInfo[NSAppleScriptErrorMessage] ?: @"Unknown error"];
        alert.alertStyle = NSAlertStyleCritical;
        [alert runModal];
        return;
    }

    // emergency.sh performs these checks while it still has administrator
    // privileges. Treat its fixed-format token as the postcondition contract;
    // arbitrary script output never enters telemetry.
    NSString *verification = [result.stringValue isKindOfClass:[NSString class]]
        ? result.stringValue : @"";
    BOOL settingsCleared = [verification containsString:@"settings=1"];
    BOOL hostsClean = [verification containsString:@"hosts=1"];
    BOOL pfClean = [verification containsString:@"pf=1"];
    if (!settingsCleared || !hostsClean || !pfClean) {
        SCEmitEmergencyUnlockResult(@"verify_failed",
                                    settingsCleared, hostsClean, pfClean, startedAt, nil);
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Emergency Unlock Could Not Be Verified";
        alert.informativeText = @"One or more blocking layers may still be active. Restart Fence and try again or contact support.";
        alert.alertStyle = NSAlertStyleCritical;
        [alert runModal];
        return;
    }

    // Clear commitment from NSUserDefaults (script clears daemon state, we clear app state)
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary *allDefaults = [defaults dictionaryRepresentation];
    for (NSString *key in allDefaults.allKeys) {
        if ([key hasPrefix:@"SCWeekCommitment_"] || [key hasPrefix:@"SCWeekSchedules_"]) {
            [defaults removeObjectForKey:key];
        }
    }
    [defaults removeObjectForKey:@"SCIsCommitted"];
    [defaults removeObjectForKey:@"SCRecurringCommitment"];
    [defaults removeObjectForKey:@"SCActiveTimedBreak"];
    [defaults synchronize];

    // Post notification to refresh UI
    [[NSNotificationCenter defaultCenter] postNotificationName:SCScheduleManagerDidChangeNotification object:nil];

    // Show success message
    SCEmitEmergencyUnlockResult(@"success", YES, YES, YES, startedAt, nil);
    NSAlert *successAlert = [[NSAlert alloc] init];
    successAlert.messageText = @"Emergency Unlock Complete";
    successAlert.informativeText = @"Fence ended all commitments and removed all blocks for every account on this Mac.";
    [successAlert runModal];
}

#pragma mark - Notifications

- (void)scheduleDidChange:(NSNotification *)note {
    // Skip redundant reload when the grid itself triggered the update
    // (the grid already refreshes via handleScheduleUpdate)
    if (self.isUpdatingFromGrid) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        [self reloadData];
    });
}

#pragma mark - SCWeekGridViewDelegate

- (void)weekGridView:(SCWeekGridView *)gridView didSelectBundle:(SCBlockBundle *)bundle forDay:(SCDayOfWeek)day {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];

    self.editingWeekOffset = 0;

    if (manager.hasRecurringCommitment || manager.recurringScheduleMigrationNeedsChoice) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Schedule Locked";
        alert.informativeText = manager.recurringScheduleMigrationNeedsChoice
            ? @"Choose which legacy schedule should repeat before editing."
            : @"Click Edit Schedule to make changes that increase blocking.";
        [alert runModal];
        return;
    }

    SCWeeklySchedule *schedule = [manager recurringScheduleForBundleID:bundle.bundleID];

    if (!schedule) {
        schedule = [manager createRecurringScheduleForBundle:bundle];
    }

    self.dayEditorController = [[SCDayScheduleEditorController alloc] initWithBundle:bundle
                                                                            schedule:schedule
                                                                                 day:day];
    self.dayEditorController.delegate = self;
    self.dayEditorController.isCommitted = NO;

    [self.dayEditorController beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)weekGridView:(SCWeekGridView *)gridView didRequestEditBundle:(SCBlockBundle *)bundle {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    if (manager.recurringScheduleMigrationNeedsChoice) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Bundles Locked";
        alert.informativeText = @"Choose which legacy schedule should repeat before viewing bundle details.";
        [alert runModal];
        return;
    }
    self.bundleEditorController = [[SCBundleEditorController alloc] initWithBundle:bundle];
    self.bundleEditorController.delegate = self;

    self.bundleEditorController.isCommitted =
        [manager isBundleProtected:bundle.bundleID];

    [self.bundleEditorController beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)weekGridViewDidRequestAddBundle:(SCWeekGridView *)gridView {
    [self addBundleClicked:nil];
}

#pragma mark - SCBundleSidebarViewDelegate

- (void)bundleSidebar:(SCBundleSidebarView *)sidebar didSelectBundle:(nullable SCBlockBundle *)bundle {
    // Update focus state
    self.focusedBundleID = bundle.bundleID;

    // Update calendar grid with new focus
    self.calendarGridView.focusedBundleID = self.focusedBundleID;
    [self.calendarGridView reloadData];
    [self updateScheduleEditUI];
}

- (void)bundleSidebarDidRequestAddBundle:(SCBundleSidebarView *)sidebar {
    [self addBundleClicked:nil];
}

- (void)bundleSidebar:(SCBundleSidebarView *)sidebar didRequestEditBundle:(SCBlockBundle *)bundle {
    if (self.scheduleEditBaseline != nil) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Finish Editing Your Schedule";
        alert.informativeText = @"Save or cancel your schedule changes before editing a bundle.";
        [alert beginSheetModalForWindow:self.window completionHandler:nil];
        return;
    }
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    if (manager.recurringScheduleMigrationNeedsChoice) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Bundles Locked";
        alert.informativeText = @"Choose which legacy schedule should repeat before viewing bundle details.";
        [alert runModal];
        return;
    }
    self.bundleEditorController = [[SCBundleEditorController alloc] initWithBundle:bundle];
    self.bundleEditorController.delegate = self;

    self.bundleEditorController.isCommitted =
        [manager isBundleProtected:bundle.bundleID];

    [self.bundleEditorController beginSheetModalForWindow:self.window completionHandler:nil];
}

#pragma mark - SCCalendarGridViewDelegate

- (void)calendarGrid:(SCCalendarGridView *)grid didUpdateSchedule:(SCWeeklySchedule *)schedule forBundleID:(NSString *)bundleID {
    if (self.scheduleEditBaseline != nil) {
        if (self.scheduleEditSaving || ![[SCScheduleManager sharedManager] isRecurringSchedule:schedule validActiveEditOfSchedule:self.scheduleEditBaseline[bundleID]]) {
            [self reloadData];
            return;
        }
        self.scheduleEditDraft[bundleID] = [schedule copy];
        self.bundleSidebar.schedules = self.scheduleEditDraft;
        [self updateScheduleEditUI];
        return;
    }
    self.isUpdatingFromGrid = YES; // The grid already displays this change.
    [self saveScheduleWithUndo:schedule];
    self.isUpdatingFromGrid = NO;
}

- (void)saveScheduleWithUndo:(SCWeeklySchedule *)schedule {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    if (![manager bundleWithID:schedule.bundleID]) return; // Deleted since the edit.

    // The first drag on a new bundle has no saved row yet.
    SCWeeklySchedule *previous = [manager recurringScheduleForBundleID:schedule.bundleID] ?:
        [SCWeeklySchedule emptyScheduleForBundleID:schedule.bundleID];
    if ([previous.toDictionary isEqual:schedule.toDictionary]) return;
    [[self.calendarGridView.undoManager prepareWithInvocationTarget:self] saveScheduleWithUndo:previous];
    [manager updateRecurringSchedule:schedule];
}

- (void)calendarGridDidClickEmptyArea:(SCCalendarGridView *)grid {
    // Clear focus - return to All-Up state
    self.focusedBundleID = nil;
    self.bundleSidebar.selectedBundleID = nil;
    [self.bundleSidebar reloadData];
    self.calendarGridView.focusedBundleID = nil;
    [self.calendarGridView reloadData];
}

- (void)calendarGrid:(SCCalendarGridView *)grid didRequestEditBundle:(SCBlockBundle *)bundle forDay:(SCDayOfWeek)day {
    if (self.scheduleEditBaseline != nil) {
        [self showScheduleEditRules:nil];
        return;
    }
    // Open the day editor sheet for detailed editing
    SCScheduleManager *manager = [SCScheduleManager sharedManager];

    self.editingWeekOffset = 0;

    if (manager.hasRecurringCommitment || manager.recurringScheduleMigrationNeedsChoice) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Schedule Locked";
        alert.informativeText = manager.recurringScheduleMigrationNeedsChoice
            ? @"Choose which legacy schedule should repeat before editing."
            : @"Click Edit Schedule to make changes that increase blocking.";
        [alert runModal];
        return;
    }

    SCWeeklySchedule *schedule = [manager recurringScheduleForBundleID:bundle.bundleID];
    if (!schedule) {
        schedule = [manager createRecurringScheduleForBundle:bundle];
    }

    self.dayEditorController = [[SCDayScheduleEditorController alloc] initWithBundle:bundle
                                                                            schedule:schedule
                                                                                 day:day];
    self.dayEditorController.delegate = self;
    self.dayEditorController.isCommitted = NO;

    [self.dayEditorController beginSheetModalForWindow:self.window completionHandler:nil];
}

- (void)calendarGridDidAttemptInteractionWithoutFocus:(SCCalendarGridView *)grid {
    [self showSelectBundleWarning];
}

- (void)calendarGridDidAttemptRestrictedEdit:(SCCalendarGridView *)grid {
    [self showCalendarWarningWithMessage:@"Stricter edits only — shrink Allow windows or expand Block windows."];
}

#pragma mark - Warning UI

- (void)showSelectBundleWarning {
    NSString *message = ([SCScheduleManager sharedManager].bundles.count == 0)
        ? @"To create a window — create a bundle first"
        : @"To create a window — select a bundle first";
    [self showCalendarWarningWithMessage:message];
}

- (void)showCalendarWarningWithMessage:(NSString *)message {
    // Don't show multiple warnings at once
    static BOOL isShowingWarning = NO;
    if (isShowingWarning) return;
    isShowingWarning = YES;

    // Create frosted glass toast (like status pills but grey)
    NSFont *messageFont = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    CGFloat toastWidth = MIN(self.calendarGridView.bounds.size.width - 24,
        ceil([message sizeWithAttributes:@{NSFontAttributeName: messageFont}].width) + 32);
    CGFloat toastHeight = 42;

    // Container view holds the shadow (decoupled from blur clipping)
    NSView *toastContainer = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, toastWidth, toastHeight)];
    toastContainer.wantsLayer = YES;
    toastContainer.layer.backgroundColor = [NSColor clearColor].CGColor;
    toastContainer.layer.masksToBounds = NO;  // Allow shadow to render outside bounds

    // Pill-shaped shadow on container
    toastContainer.layer.shadowColor = [NSColor blackColor].CGColor;
    toastContainer.layer.shadowOpacity = 0.5;
    toastContainer.layer.shadowOffset = CGSizeMake(0, -4);
    toastContainer.layer.shadowRadius = 15;
    CGPathRef shadowPath = CGPathCreateWithRoundedRect(toastContainer.bounds, toastHeight / 2, toastHeight / 2, NULL);
    toastContainer.layer.shadowPath = shadowPath;
    CGPathRelease(shadowPath);

    toastContainer.alphaValue = 0;

    // Visual effect view (the pill itself) - clips blur to rounded corners
    NSVisualEffectView *toast = [[NSVisualEffectView alloc] initWithFrame:toastContainer.bounds];
    toast.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    toast.material = NSVisualEffectMaterialToolTip;
    toast.state = NSVisualEffectStateActive;
    toast.wantsLayer = YES;
    toast.layer.cornerRadius = toastHeight / 2;
    toast.layer.masksToBounds = YES;  // Clip blur to pill shape

    // Add subtle border for definition
    toast.layer.borderWidth = 1.0;
    toast.layer.borderColor = [[NSColor grayColor] colorWithAlphaComponent:0.3].CGColor;

    [toastContainer addSubview:toast];

    // Add label with contextual message
    NSTextField *label = [NSTextField labelWithString:message];
    label.font = messageFont;
    label.textColor = [NSColor labelColor];
    label.alignment = NSTextAlignmentCenter;
    label.frame = NSMakeRect(12, (toastHeight - 32) / 2, toastWidth - 24, 32);
    label.maximumNumberOfLines = 2;
    [toast addSubview:label];

    // Position toast near top center of calendar grid
    NSRect gridFrame = self.calendarGridView.frame;
    toastContainer.frame = NSMakeRect(
        gridFrame.origin.x + (gridFrame.size.width - toastWidth) / 2,
        gridFrame.origin.y + gridFrame.size.height - 50,
        toastWidth, toastHeight
    );
    [self.calendarGridView.superview addSubview:toastContainer positioned:NSWindowAbove relativeTo:self.calendarGridView];

    // Flash calendar border red
    CALayer *flashLayer = [CALayer layer];
    flashLayer.frame = self.calendarGridView.layer.bounds;
    flashLayer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    flashLayer.zPosition = 1000;  // Stay on top of grid content
    flashLayer.borderColor = [NSColor systemRedColor].CGColor;
    flashLayer.borderWidth = 2.0;
    flashLayer.cornerRadius = 4.0;
    flashLayer.opacity = 0;
    [self.calendarGridView.layer addSublayer:flashLayer];

    // Animate toast in, hold, then out
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.4;
        toastContainer.animator.alphaValue = 1.0;
        flashLayer.opacity = 0.8;
    } completionHandler:^{
        // Flash out
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = 0.6;
            flashLayer.opacity = 0;
        } completionHandler:nil];

        // Hold then fade out toast
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
                context.duration = 0.3;
                toastContainer.animator.alphaValue = 0;
            } completionHandler:^{
                [toastContainer removeFromSuperview];
                [flashLayer removeFromSuperlayer];
                isShowingWarning = NO;
            }];
        });
    }];
}

#pragma mark - SCDayScheduleEditorDelegate

- (void)dayScheduleEditor:(SCDayScheduleEditorController *)editor
         didSaveSchedule:(SCWeeklySchedule *)schedule
                  forDay:(SCDayOfWeek)day {
    [self saveScheduleWithUndo:schedule];
    self.dayEditorController = nil;
}

- (void)dayScheduleEditorDidCancel:(SCDayScheduleEditorController *)editor {
    self.dayEditorController = nil;
}

#pragma mark - SCBundleEditorDelegate

- (void)bundleEditor:(SCBundleEditorController *)editor didSaveBundle:(SCBlockBundle *)bundle {
    [self saveBundleWithUndo:bundle forID:bundle.bundleID];
    self.bundleEditorController = nil;
}

// A nil previous value means Undo should remove just the newly added row.
- (void)saveBundleWithUndo:(nullable SCBlockBundle *)bundle forID:(NSString *)bundleID {
    SCScheduleManager *manager = SCScheduleManager.sharedManager;
    SCBlockBundle *previous = [manager bundleWithID:bundleID];
    if ([previous.toDictionary isEqual:bundle.toDictionary]) return;
    if (!manager.hasRecurringCommitment) {
        [[self.calendarGridView.undoManager prepareWithInvocationTarget:self] saveBundleWithUndo:[previous copy] forID:bundleID];
    }
    if (!bundle) {
        [manager removeBundleWithID:bundleID];
    } else if (previous) {
        [manager updateBundle:bundle];
    } else {
        self.focusedBundleID = nil;
        [manager addBundle:bundle];
    }
}

- (void)bundleEditorDidCancel:(SCBundleEditorController *)editor {
    self.bundleEditorController = nil;
}

- (void)bundleEditor:(SCBundleEditorController *)editor didDeleteBundle:(SCBlockBundle *)bundle {
    SCScheduleManager *manager = [SCScheduleManager sharedManager];
    [manager removeBundleWithID:bundle.bundleID];
    // Explicit Delete is irreversible. Older actions must not recreate that row.
    [self.calendarGridView.undoManager removeAllActions];
    self.bundleEditorController = nil;
}

#pragma mark - SCMenuBarControllerDelegate

- (void)menuBarControllerDidRequestOpenApp:(SCMenuBarController *)controller {
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

#pragma mark - Keyboard Handling

- (void)cancelOperation:(id)sender {
    // Escape key - progressive: first clear selection, then clear focus
    if ([self.calendarGridView hasSelectedBlock]) {
        [self.calendarGridView clearAllSelections];
    } else if (self.focusedBundleID) {
        [self calendarGridDidClickEmptyArea:self.calendarGridView];
    }
}

@end
