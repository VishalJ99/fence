//
//  SCUIUtilities.h
//  SelfControl
//
//  Created by Charlie Stigler on 1/20/21.
//

#import <Foundation/Foundation.h>
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@protocol SCEditorDraft <NSObject>
- (BOOL)hasUnsavedChanges;
- (void)cancelClicked:(id)sender;
@end

@interface SCUIUtilities : NSObject
+ (void)closeEditor:(NSWindow *)sheet quitting:(BOOL)quit;

#pragma mark - Frosted Glass Styling

/// Applies frosted glass styling to a window (transparent background, no title bar)
+ (void)applyFrostedGlassStyleToWindow:(NSWindow*)window;

/// Creates and configures an NSVisualEffectView with frosted glass appearance
/// @param frame The frame for the visual effect view
/// @param cornerRadius The corner radius (default 12pt for subtle, 30pt for pill-shaped)
+ (NSVisualEffectView*)createFrostedGlassViewWithFrame:(NSRect)frame cornerRadius:(CGFloat)cornerRadius;

/// Applies frosted glass styling to an existing view's layer
+ (void)applyFrostedGlassLayerStyleToView:(NSView*)view cornerRadius:(CGFloat)cornerRadius;

#pragma mark - Block Status

+ (void)confirmWebsite:(NSString *)input inWindow:(NSWindow *)window add:(void (^)(NSString *entry))add;
+ (BOOL)canBlockAppWithIdentifier:(NSString *)bundleID inWindow:(NSWindow *)window;

// Returns YES if, according to settings or the hostfile, the
// SelfControl block is running  Returns NO if it is not.
+ (BOOL)blockIsRunning;

// Checks whether a network connection is available by checking the reachabilty
// of google.com  This method may not be correct if the network configuration
// was just changed a few seconds ago.
+ (BOOL)networkConnectionIsAvailable;

+ (BOOL)promptBrowserRestartIfNecessary;

+ (NSString*)blockTeaserStringWithMaxLength:(NSInteger)maxStringLen;

// presents an error via a popup in the app
// this is mostly just a pass-through to [NSApp presentError:],
// but it first checks if the error is in the SelfControl domain
// and if so tries to fill in additional error fields
+ (void)presentError:(NSError*)err;

@end

NS_ASSUME_NONNULL_END
