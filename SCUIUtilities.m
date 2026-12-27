//
//  SCUIUtilities.m
//  SelfControl
//
//  Created by Charlie Stigler on 1/20/21.
//

#import "SCUIUtilities.h"
#import "SCBlockEntry.h"
#import "NSString+IPAddress.h"
#import <SystemConfiguration/SystemConfiguration.h>
#import <QuartzCore/QuartzCore.h>

@implementation SCUIUtilities

+ (void)closeEditor:(NSWindow *)sheet quitting:(BOOL)quit {
    id<SCEditorDraft> editor = (id)sheet.windowController;
    void (^close)(void) = ^{
        [editor cancelClicked:sheet];
        if (quit) dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
    };
    if (![editor hasUnsavedChanges]) {
        close();
        return;
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = quit ? @"Quit and discard your changes?" : @"Discard your changes?";
    [alert addButtonWithTitle:@"Keep Editing"];
    [alert addButtonWithTitle:@"Discard Changes"];
    [alert beginSheetModalForWindow:sheet completionHandler:^(NSModalResponse response) {
        if (response == NSAlertSecondButtonReturn) close();
    }];
}

+ (void)confirmWebsite:(NSString *)input inWindow:(NSWindow *)window add:(void (^)(NSString *))add {
    NSString *text = [input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *canonical = [SCMiscUtilities canonicalBlockEntryFromString:text];
    if (!canonical || [canonical hasPrefix:@"app:"]) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Invalid Website";
        alert.informativeText = @"Enter a domain, IP address or website URL.";
        [alert beginSheetModalForWindow:window completionHandler:nil];
        return;
    }

    SCBlockEntry *entry = [SCBlockEntry entryFromString:canonical];
    BOOL allHosts = [entry.hostname isEqualToString:@"*"];
    BOOL network = entry.maskLen > 0 && entry.maskLen < (entry.hostname.isValidIPv6Address ? 128 : 32);
    BOOL unsupportedPort = entry.port && entry.usesSharedGoogleAddresses;
    NSURLComponents *url = [NSURLComponents componentsWithString:
        [text containsString:@"://"] ? text : [@"//" stringByAppendingString:text]];
    BOOL page = (!entry.maskLen && url.path.length > 1) || url.query.length || url.fragment.length;
    if (!page && !unsupportedPort && !allHosts && !network) {
        add(canonical);
        return;
    }

    NSString *site = unsupportedPort ? entry.hostname : canonical;
    NSAlert *alert = [NSAlert new];
    NSString *action = @"Add Entire Site";
    if (network) {
        alert.messageText = @"Block an entire network?";
        alert.informativeText = [NSString stringWithFormat:
            @"%@ covers multiple IP addresses. If you meant a web address, cancel and include http:// or https://.", canonical];
        action = @"Block Network";
    } else if (allHosts) {
        action = @"Block This Port";
        alert.messageText = [NSString stringWithFormat:@"Block port %ld across this Mac?", (long)entry.port];
        alert.informativeText = @"This affects every app and website using that port in all Mac accounts. To block one site, cancel and enter its name.";
    } else {
        alert.messageText = [NSString stringWithFormat:@"Add all of %@?", site];
        alert.informativeText = unsupportedPort
            ? @"Fence can only block this site as a whole. It can’t limit the block to one port."
            : @"Fence will block every page on this site during blocked hours.";
    }
    [alert addButtonWithTitle:@"Cancel"];
    [alert addButtonWithTitle:action];
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        if (response == NSAlertSecondButtonReturn) add(site);
    }];
}

+ (BOOL)canBlockAppWithIdentifier:(NSString *)bundleID inWindow:(NSWindow *)window {
    if (![bundleID isEqualToString:SCFenceAppBundleIdentifier]) return YES;
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Fence can’t block itself";
    alert.informativeText = @"You need Fence to open Emergency Unlock or end your commitment.";
    [alert beginSheetModalForWindow:window completionHandler:nil];
    return NO;
}

#pragma mark - Frosted Glass Styling

+ (void)applyFrostedGlassStyleToWindow:(NSWindow*)window {
    // Make window transparent so the visual effect view shows through
    window.backgroundColor = NSColor.clearColor;
    window.opaque = NO;

    // Hide the title bar but keep window controls
    window.titlebarAppearsTransparent = YES;
    window.titleVisibility = NSWindowTitleHidden;

    // Allow content to extend into title bar area
    window.styleMask |= NSWindowStyleMaskFullSizeContentView;

    // Enable shadow for depth
    window.hasShadow = YES;
}

+ (NSVisualEffectView*)createFrostedGlassViewWithFrame:(NSRect)frame cornerRadius:(CGFloat)cornerRadius {
    NSVisualEffectView* visualEffectView = [[NSVisualEffectView alloc] initWithFrame:frame];

    // Configure the frosted glass material (same as HoldApp)
    visualEffectView.material = NSVisualEffectMaterialPopover;
    visualEffectView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    visualEffectView.state = NSVisualEffectStateActive;

    // Configure layer for rounded corners and border
    visualEffectView.wantsLayer = YES;
    visualEffectView.layer.cornerRadius = cornerRadius;
    visualEffectView.layer.cornerCurve = kCACornerCurveContinuous; // Organic Apple-style curves
    visualEffectView.layer.masksToBounds = YES;

    // Add subtle white border (same as HoldApp - 1pt at 0.2 alpha)
    visualEffectView.layer.borderWidth = 1.0;
    visualEffectView.layer.borderColor = [NSColor.whiteColor colorWithAlphaComponent:0.2].CGColor;

    return visualEffectView;
}

+ (void)applyFrostedGlassLayerStyleToView:(NSView*)view cornerRadius:(CGFloat)cornerRadius {
    view.wantsLayer = YES;
    view.layer.cornerRadius = cornerRadius;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    view.layer.masksToBounds = YES;
    view.layer.borderWidth = 1.0;
    view.layer.borderColor = [NSColor.whiteColor colorWithAlphaComponent:0.2].CGColor;
}

#pragma mark - Block Teaser

+ (NSString*)blockTeaserStringWithMaxLength:(NSInteger)maxStringLen {
    NSArray<NSString*>* blocklist;
    BOOL isAllowlist;
    
    // if we've got a block running (and it's from the modern system),
    // the real source of truth is secured settings.
    // if no block is running (or it's an old-school one), the best we've got is what's in defaults
    if ([SCBlockUtilities modernBlockIsRunning]) {
        SCSettings* settings = [SCSettings sharedSettings];
        blocklist = [settings valueForKey: @"ActiveBlocklist"];
        isAllowlist = [settings boolForKey: @"ActiveBlockAsWhitelist"];
    } else {
        NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
        blocklist = [defaults arrayForKey: @"Blocklist"];
        isAllowlist = [defaults boolForKey: @"BlockAsWhitelist"];
    }
    
    // special strings if the list is empty
    if (blocklist.count == 0) {
        if (isAllowlist) {
            return @"Blocking the entire Internet";
        } else {
            return @"Blocking nothing (blocklist is empty)";
        }
    }
    
    NSString* startStr;
    if (isAllowlist) {
        startStr = @"Blocking the entire Internet EXCEPT ";
    } else {
        startStr = @"Blocking ";
    }
    
    NSMutableString* siteStr = [NSMutableString stringWithCapacity: (NSUInteger)maxStringLen];
    NSInteger ESTIMATED_OTHERS_STR_LEN = 15; // this is a guesstimate of how long the end-string will be - we don't really know yet
    NSInteger MAX_SITE_CHARS = (NSInteger)maxStringLen - (NSInteger)startStr.length - ESTIMATED_OTHERS_STR_LEN;
    NSInteger MAX_HOSTS_IN_STRING = 3;
    NSInteger hostsInString = 0;
    NSInteger curIndex = 0;

    for (NSString* hostString in blocklist) {
        // don't go over our max host allotment
        if (hostsInString + 1 > MAX_HOSTS_IN_STRING) break;

        // don't go over our max string length
        if ((NSInteger)hostString.length + (NSInteger)siteStr.length > MAX_SITE_CHARS) break;

        if (hostsInString > 0) {
            if (blocklist.count > 2) {
                [siteStr appendString: @", "];
            } else {
                [siteStr appendString: @" "];
            }
        }
        
        if (curIndex == ((NSInteger)blocklist.count - 1) && (NSInteger)blocklist.count > 1) {
            [siteStr appendFormat: @"and %@", hostString];
        } else {
            [siteStr appendString: hostString];
        }

        hostsInString++;

        curIndex++;
    }
    
    NSInteger numOthers = (NSInteger)blocklist.count - hostsInString;
    if (numOthers > 0) {
        if (hostsInString == 0) {
            [siteStr appendFormat: @"%ld %@", (long)numOthers, numOthers > 1 ? @"sites" : @"site"];
        } else if (hostsInString <= 2) {
            [siteStr appendFormat: @" and %ld %@", (long)numOthers, numOthers > 1 ? @"others" : @"other"];
        } else {
            [siteStr appendFormat: @", and %ld %@", (long)numOthers, numOthers > 1 ? @"others" : @"other"];
        }
    }

    return [startStr stringByAppendingString: siteStr];
}

+ (BOOL)networkConnectionIsAvailable {
    SCNetworkReachabilityFlags flags;

    // This method goes haywire if Google ever goes down...
    SCNetworkReachabilityRef target = SCNetworkReachabilityCreateWithName (kCFAllocatorDefault, "google.com");

    BOOL reachable = (BOOL)SCNetworkReachabilityGetFlags (target, &flags);
    
    return reachable && (flags & kSCNetworkFlagsReachable) && !(flags & kSCNetworkFlagsConnectionRequired);
}

+ (BOOL)promptBrowserRestartIfNecessary {
    NSString* ffBundleId = @"org.mozilla.firefox";
    NSArray<NSRunningApplication*>* runningFF = [NSRunningApplication runningApplicationsWithBundleIdentifier: ffBundleId];
    if (runningFF.count < 1) {
        // Firefox isn't running, no stress!
        return NO;
    }

    // all UI stuff MUST be done on the main thread
    if (![NSThread isMainThread]) {
        __block BOOL retVal = NO;
        dispatch_sync(dispatch_get_main_queue(), ^{
            retVal = [SCUIUtilities promptBrowserRestartIfNecessary];
        });
        return retVal;
    }

    NSString* RESTART_FF_SUPPRESSION_KEY = @"SuppressRestartFirefoxWarning";
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];

    // if they don't want the warnings, they don't get the warnings
    if ([defaults boolForKey: RESTART_FF_SUPPRESSION_KEY]) {
        return NO;
    }

    NSAlert* alert = [[NSAlert alloc] init];
    [alert setMessageText: NSLocalizedString(@"Restart Firefox", "FireFox browser restart prompt")];
    [alert setInformativeText:NSLocalizedString(@"Fence's block may not work properly in Firefox until you restart the browser. Do you want to quit Firefox now?", @"Message explaining Firefox restart requirement")];
    [alert addButtonWithTitle: NSLocalizedString(@"Quit Firefox", @"Button to quit Firefox")];
    [alert addButtonWithTitle: NSLocalizedString(@"Continue Without Restart", "Button to decline restarting Firefox")];
    alert.showsSuppressionButton = YES;

    NSModalResponse modalResponse = [alert runModal];
    if (alert.suppressionButton.state == NSControlStateValueOn) {
        // no more warnings, they say
        [defaults setBool: YES forKey: RESTART_FF_SUPPRESSION_KEY];
    }
    if (modalResponse == NSAlertFirstButtonReturn) {
        for (NSRunningApplication* ff in runningFF) {
            [ff terminate];
        }
        
        return YES;
    }
    
    return NO;
}

+ (BOOL)blockIsRunning {
    // we'll say a block is running if we find the block info, but
    // also, importantly, if we find a block still going in the hosts file
    // that way if this happens, the user will still see the timer window -
    // which will let them manually clear the remaining block info after 10 seconds
    return [SCBlockUtilities anyBlockIsRunning] || [SCBlockUtilities blockRulesFoundOnSystem];
}

+ (void)presentError:(NSError*)err {
    if (err == nil) return;

    // When errors are generated in the daemon, they generally don't have access to the localized .strings
    // files which are in our bundle, so the errors won't have a proper localized description.
    if ([err.domain isEqualToString: kSelfControlErrorDomain] && [err.userInfo[@"SCDescriptionNotFound"] boolValue]) {
        err = [SCErr errorWithCode: err.code];
    }
    
    // we don't present auth cancelled errors, since they generally don't indicate a "real" problem
    if ([SCMiscUtilities errorIsAuthCanceled: err]) return;
    
    // always present errors on the main thread since it's a UI task
    [NSApp performSelectorOnMainThread: @selector(presentError:)
                            withObject: err
                         waitUntilDone: YES];
}

@end
