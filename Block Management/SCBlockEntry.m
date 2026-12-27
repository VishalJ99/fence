//
//  SCBlockEntry.m
//  SelfControl
//
//  Created by Charlie Stigler on 1/20/21.
//

#import "SCBlockEntry.h"
#import "SCMiscUtilities.h"
#import "NSString+IPAddress.h"

@implementation SCBlockEntry

- (instancetype)init {
    return [self initWithHostname: nil port: 0 maskLen: 0];
}
- (instancetype)initWithHostname:(NSString*)hostname {
    return [self initWithHostname: hostname port: 0 maskLen: 0];
}
- (instancetype)initWithHostname:(NSString*)hostname port:(NSInteger)port maskLen:(NSInteger)maskLen {
    if (self = [super init]) {
        _hostname = hostname;
        _port = port;
        _maskLen = maskLen;
    }
    return self;
}

+ (instancetype)entryWithHostname:(NSString*)hostname port:(NSInteger)port maskLen:(NSInteger)maskLen {
    return [[SCBlockEntry alloc] initWithHostname: hostname port: port maskLen: maskLen];
}

+ (instancetype)entryWithHostname:(NSString*)hostname {
    return [[SCBlockEntry alloc] initWithHostname: hostname];
}

+ (instancetype)entryWithAppBundleID:(NSString*)bundleID {
    SCBlockEntry* entry = [[SCBlockEntry alloc] init];
    entry.appBundleID = bundleID;
    entry.hostname = nil;
    entry.port = 0;
    entry.maskLen = 0;
    return entry;
}

+ (instancetype)entryFromString:(NSString*)hostString {
    NSString* canonicalEntry = [SCMiscUtilities canonicalBlockEntryFromString:hostString];
    if (canonicalEntry == nil) return nil;

    // Handle app: prefix for app blocking
    if ([canonicalEntry hasPrefix:@"app:"]) {
        NSString* bundleID = [canonicalEntry substringFromIndex:4];
        return [SCBlockEntry entryWithAppBundleID:bundleID];
    }

    NSString* hostname = nil;
    NSInteger maskLen = 0;
    NSInteger port = 0;

    NSRange slash = [canonicalEntry rangeOfString:@"/"];
    NSString* hostPort = (slash.location == NSNotFound)
        ? canonicalEntry
        : [canonicalEntry substringToIndex:slash.location];

    if (slash.location != NSNotFound) {
        NSString* maskPort = [canonicalEntry substringFromIndex:NSMaxRange(slash)];
        NSArray<NSString*>* maskPortParts = [maskPort componentsSeparatedByString:@":"];
        maskLen = [maskPortParts[0] integerValue];
        if (maskPortParts.count == 2) port = [maskPortParts[1] integerValue];
    }

    if ([hostPort hasPrefix:@"["]) {
        NSRange closingBracket = [hostPort rangeOfString:@"]"];
        hostname = [hostPort substringWithRange:NSMakeRange(1, closingBracket.location - 1)];
        NSString* suffix = [hostPort substringFromIndex:NSMaxRange(closingBracket)];
        if (suffix.length > 1) port = [[suffix substringFromIndex:1] integerValue];
    } else {
        NSArray<NSString*>* colonParts = [hostPort componentsSeparatedByString:@":"];
        if (colonParts.count == 2) {
            hostname = colonParts[0];
            port = [colonParts[1] integerValue];
        } else {
            // Zero or multiple colons means a host without a port; the multiple
            // colon case is an unbracketed IPv6 address.
            hostname = hostPort;
        }
    }

    return [SCBlockEntry entryWithHostname: hostname port: port maskLen: maskLen];
}

- (NSString*)description {
    if ([self isAppEntry]) {
        return [NSString stringWithFormat: @"[Entry: appBundleID = %@]", self.appBundleID];
    }
    return [NSString stringWithFormat: @"[Entry: hostname = %@, port = %ld, maskLen = %ld]", self.hostname, (long)self.port, (long)self.maskLen];
}

- (BOOL)belongsToDomain:(NSString *)domain {
    return [self.hostname isEqual:domain] || [self.hostname hasSuffix:[@"." stringByAppendingString:domain]];
}

- (NSArray<NSString *> *)relatedBlockEntries {
    if (self.isAppEntry || self.hostname.isValidIPAddress || [self.hostname isEqual:@"*"]) return @[];
    NSMutableArray *hosts = [NSMutableArray array];
    if ([self belongsToDomain:@"facebook.com"]) {
        // pulled list of facebook IP ranges from https://developers.facebook.com/docs/sharing/webmasters/crawler
        // TODO: pull these automatically by running:
        // whois -h whois.radb.net -- '-i origin AS32934' | grep ^route
        // (looks like they now use 2 different AS numbers: https://www.facebook.com/peering/)
        NSArray* facebookIPs = @[@"31.13.24.0/21",
                                 @"31.13.64.0/18",
                                 @"45.64.40.0/22",
                                 @"66.220.144.0/20",
                                 @"69.63.176.0/20",
                                 @"69.171.224.0/19",
                                 @"74.119.76.0/22",
                                 @"102.132.96.0/20",
                                 @"103.4.96.0/22",
                                 @"129.134.0.0/16",
                                 @"147.75.208.0/20",
                                 @"157.240.0.0/16",
                                 @"173.252.64.0/18",
                                 @"179.60.192.0/22",
                                 @"185.60.216.0/22",
                                 @"185.89.216.0/22",
                                 @"199.201.64.0/22",
                                 @"204.15.20.0/22"];
        [hosts addObjectsFromArray:facebookIPs];
    }
    if ([self belongsToDomain:@"twitter.com"]) [hosts addObject:@"api.twitter.com"];
    if ([self belongsToDomain:@"netflix.com"]) {
        [hosts addObjectsFromArray:@[@"assets.nflxext.com", @"codex.nflxext.com", @"nflxext.com"]];
    }
    [hosts addObject:[self.hostname hasPrefix:@"www."] ? [self.hostname substringFromIndex:4]
        : [@"www." stringByAppendingString:self.hostname]];
    if (self.port) {
        for (NSUInteger i = 0; i < hosts.count; i++) {
            hosts[i] = [NSString stringWithFormat:@"%@:%ld", hosts[i], (long)self.port];
        }
    }
    return hosts;
}

- (BOOL)usesSharedGoogleAddresses {
    static NSPredicate *predicate;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString* googleRegex = @"^([a-z0-9]+\\.)*(google|youtube|picasa|sketchup|blogger|blogspot)\\.([a-z]{1,3})(\\.[a-z]{1,3})?$";
        predicate = [NSPredicate predicateWithFormat:@"SELF MATCHES %@", googleRegex];
    });
    return [predicate evaluateWithObject:self.hostname];
}

- (BOOL)isAppEntry {
    return self.appBundleID != nil && self.appBundleID.length > 0;
}

// method implementations of isEqual, isEqualToEntry, and hash are based on this answer from StackOverflow: https://stackoverflow.com/q/254281

- (BOOL)isEqual:(id)other {
    if (other == self)
        return YES;
    if (!other || ![other isKindOfClass: [self class]])
        return NO;
    return [self isEqualToEntry: other];
}

- (BOOL)isEqualToEntry:(SCBlockEntry*)otherEntry {
    if (otherEntry == nil) return NO;
    if (self == otherEntry) return YES;

    // Handle app entries
    if ([self isAppEntry] || [otherEntry isAppEntry]) {
        // Both must be app entries with matching bundle IDs
        if (![self isAppEntry] || ![otherEntry isAppEntry]) return NO;
        return [self.appBundleID isEqualToString:otherEntry.appBundleID];
    }

    // Handle network entries (existing logic)
    if ([self.hostname isEqualToString: otherEntry.hostname] && self.port == otherEntry.port && self.maskLen == otherEntry.maskLen) {
        return YES;
    } else {
        return NO;
    }
}

- (NSUInteger)hash {
    NSUInteger prime = 31;
    NSUInteger result = 1;

    // Hash app entries differently
    if ([self isAppEntry]) {
        result = prime * result + [self.appBundleID hash];
        return result;
    }

    // Hash network entries (existing logic)
    if (self.hostname == nil) {
        result = prime * result;
    } else {
        result = prime * result + [self.hostname hash];
    }

    result = prime * result + (NSUInteger)self.port;
    result = prime * result + (NSUInteger)self.maskLen;

    return result;
}

@end
