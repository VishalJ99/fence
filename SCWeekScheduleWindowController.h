//
//  SCWeekScheduleWindowController.h
//  SelfControl
//
//  Main window controller for the weekly schedule view.
//  Shows the week grid, current status, and controls for bundles and commitment.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SCWeekScheduleWindowController : NSWindowController

/// Show the week schedule window
- (void)showWindow:(nullable id)sender;

/// Reload all data
- (void)reloadData;

/// Returns YES if a changed schedule draft needs a decision before Close or Quit.
- (BOOL)confirmDiscardIfNeeded:(void (^)(BOOL discard))completion;

/// Present the existing recurring-commitment extension sheet.
- (void)presentExtendCommitmentSheet;

/// Whether an extension request is awaiting its daemon reply.
@property (nonatomic, readonly) BOOL commitmentExtensionInFlight;

/// Counts and booleans describing the actual calendar presentation. No bundle
/// names, identifiers, entries, or schedule times are included.
- (NSDictionary<NSString *, NSNumber *> *)telemetryRenderSnapshot;

@end

NS_ASSUME_NONNULL_END
