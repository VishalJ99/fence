//
//  HostFileBlocker.m
//  SelfControl
//
//  Created by Charlie Stigler on 4/28/09.
//  Copyright 2009 Eyebeam.

// This file is part of SelfControl.
//
// SelfControl is free software:  you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.

// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
    
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.

#import "HostFileBlocker.h"
#import "SCDebugUtilities.h"
#include <stdio.h>
#include <unistd.h>

NSString* const kHostFileBlockerPath = @"/etc/hosts";
NSString* const kHostFileBlockerSelfControlHeader = @"# BEGIN SELFCONTROL BLOCK";
NSString* const kHostFileBlockerSelfControlFooter = @"# END SELFCONTROL BLOCK";
NSErrorDomain const SCHostFileBlockerErrorDomain = @"SCHostFileBlockerErrorDomain";
NSString* const kDefaultHostsFileContents = @"##\n"
"# Host Database\n"
"#\n"
"# localhost is used to configure the loopback interface\n"
"# when the system is booting.  Do not change this entry.\n"
"##\n"
"127.0.0.1	localhost\n"
"255.255.255.255	broadcasthost\n"
"::1             localhost\n"
"fe80::1%lo0	localhost\n\n";

static NSMutableString *SCReadHostsFile(NSString *path, NSStringEncoding *encoding, NSError **error) {
    NSError *readError = nil;
    NSMutableString *contents = [NSMutableString stringWithContentsOfFile:path usedEncoding:encoding error:&readError];
    if (!contents && [readError.domain isEqual:NSCocoaErrorDomain] &&
        (readError.code == NSFileReadUnknownStringEncodingError || readError.code == NSFileReadInapplicableStringEncodingError)) {
        // Latin-1 preserves each byte of legacy comments while we edit ASCII rules.
        contents = [NSMutableString stringWithContentsOfFile:path encoding:NSISOLatin1StringEncoding error:&readError];
        if (contents && encoding) *encoding = NSISOLatin1StringEncoding;
    }
    if (error) *error = contents ? nil : readError;
    return contents;
}

// Leave malformed sections intact so cleanup reports failure instead of guessing ownership.
static NSMutableString *SCWithoutHostsBlock(NSString *text) {
    NSMutableString *kept = [NSMutableString string];
    NSRegularExpression *rule = [NSRegularExpression regularExpressionWithPattern:@"\\A(?:0\\.0\\.0\\.0|::)\t[^\\s#]+\\z"
                                                                          options:0 error:NULL];
    BOOL inside = NO;
    for (NSUInteger start = 0; start < text.length;) {
        NSRange lf = [text rangeOfString:@"\n" options:NSLiteralSearch range:NSMakeRange(start, text.length - start)];
        NSUInteger end = lf.location == NSNotFound ? text.length : NSMaxRange(lf);
        NSString *row = [text substringWithRange:NSMakeRange(start, end - start)];
        start = end;
        NSString *line = lf.location == NSNotFound ? row : [row substringToIndex:row.length - 1];
        if ([line hasSuffix:@"\r"]) line = [line substringToIndex:line.length - 1];

        if ([line isEqualToString:kHostFileBlockerSelfControlHeader]) {
            if (inside) return nil;
            inside = YES;
            // The header prepends one LF. Keep it only if two surviving lines need it.
            if ([kept hasSuffix:@"\n"] && ![kept hasSuffix:@"\r\n"])
                [kept deleteCharactersInRange:NSMakeRange(kept.length - 1, 1)];
        } else if ([line isEqualToString:kHostFileBlockerSelfControlFooter]) {
            if (!inside) return nil;
            inside = NO;
        } else {
            if (inside && [rule firstMatchInString:line options:0 range:NSMakeRange(0, line.length)]) continue;
            if (kept.length && [kept characterAtIndex:kept.length - 1] != '\n' && line.length) [kept appendString:@"\n"];
            [kept appendString:row];
        }
    }
    return inside ? nil : kept;
}

@implementation HostFileBlocker

- (instancetype)init {
    return [self initWithPath: kHostFileBlockerPath];
}
- (instancetype)initWithPath:(NSString*)path {
	if(self = [super init]) {
        hostFilePath = path;
		fileMan = [[NSFileManager alloc] init];
		strLock = [[NSLock alloc] init];
		[self revertFileContentsToDisk];
	}

	return self;
}

+ (BOOL)blockFoundInHostsFile {
    // last try if we can't find a block anywhere: check the host file, and see if a block is in there
    return [SCReadHostsFile(kHostFileBlockerPath, NULL, NULL) containsString:kHostFileBlockerSelfControlHeader];
}

- (BOOL)revertFileContentsToDisk {
	[strLock lock];

	NSError *error = nil;
	newFileContents = SCReadHostsFile(hostFilePath, &stringEnc, &error);
	if ([error.domain isEqual:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError) {
		stringEnc = NSUTF8StringEncoding;
		newFileContents = [kDefaultHostsFileContents mutableCopy];
	}
	BOOL success = newFileContents != nil;

	[strLock unlock];
	return success;
}

- (BOOL)writeNewFileContents {
    return [self writeNewFileContentsWithError:NULL];
}

- (BOOL)writeNewFileContentsWithError:(NSError**)error {
#ifdef DEBUG
    // Check debug override - if blocking is disabled, skip hosts file modification
    if ([SCDebugUtilities isDebugBlockingDisabled]) {
        NSLog(@"DEBUG: Skipping hosts file modification - debug override enabled");
        if (error) *error = nil;
        return YES;
    }
#endif

	[strLock lock];

	NSError* writeError = nil;
	BOOL ret = [newFileContents writeToFile: hostFilePath atomically: YES encoding: stringEnc error: &writeError];

	[strLock unlock];

    if (!ret && writeError == nil) {
        writeError = [NSError errorWithDomain:SCHostFileBlockerErrorDomain
                                         code:SCHostFileBlockerErrorUnknownWriteFailure
                                     userInfo:nil];
    }
    if (error) *error = writeError;
	return ret;
}

- (BOOL)verifyNewFileContentsWithError:(NSError**)error {
#ifdef DEBUG
    if ([SCDebugUtilities isDebugBlockingDisabled]) {
        if (error) *error = nil;
        return YES;
    }
#endif

    [strLock lock];
    NSString* expectedContents = [newFileContents copy];
    [strLock unlock];

    NSError* readError = nil;
    NSString* diskContents = SCReadHostsFile(hostFilePath, NULL, &readError);
    if (diskContents == nil) {
        if (readError == nil) {
            readError = [NSError errorWithDomain:SCHostFileBlockerErrorDomain
                                            code:SCHostFileBlockerErrorFileNotReadable
                                        userInfo:nil];
        }
        if (error) *error = readError;
        return NO;
    }

    if (![diskContents isEqualToString:expectedContents]) {
        if (error) {
            *error = [NSError errorWithDomain:SCHostFileBlockerErrorDomain
                                         code:SCHostFileBlockerErrorContentsMismatch
                                     userInfo:nil];
        }
        return NO;
    }

    if (error) *error = nil;
    return YES;
}

- (NSString*)backupHostFilePath {
    return [hostFilePath stringByAppendingPathExtension:@"fence-backup"];
}

- (BOOL)createBackupHostsFile {
	return [self createBackupHostsFileWithError:NULL];
}

- (BOOL)createBackupHostsFileWithError:(NSError**)error {
    NSString* backupPath = [self backupHostFilePath];
    BOOL exists = [fileMan fileExistsAtPath:hostFilePath];

	if (!newFileContents || (exists && ![fileMan isReadableFileAtPath:hostFilePath])) {
		if (error) {
            *error = [NSError errorWithDomain:SCHostFileBlockerErrorDomain
                                         code:SCHostFileBlockerErrorFileNotReadable
                                     userInfo:nil];
        }
		return NO;
	}

    if (!exists) {
        NSData *defaults = [kDefaultHostsFileContents dataUsingEncoding:NSUTF8StringEncoding];
        if (![defaults writeToFile:hostFilePath options:NSDataWritingWithoutOverwriting error:error]) return NO;
    }

    // The backup is a sibling of the live file. Never recursively remove a collision.
    if ([fileMan fileExistsAtPath:backupPath] && ![self deleteBackupHostsFile]) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteFileExistsError userInfo:nil];
        return NO;
    }
    return [fileMan copyItemAtPath:hostFilePath toPath:backupPath error:error];
}

- (BOOL)deleteBackupHostsFile {
    NSString* path = [self backupHostFilePath];
    return [[[fileMan attributesOfItemAtPath:path error:nil] fileType] isEqual:NSFileTypeRegular] &&
        unlink(path.fileSystemRepresentation) == 0;
}

- (BOOL)restoreBackupHostsFile {
    NSString* path = [self backupHostFilePath];
    if (![[[fileMan attributesOfItemAtPath:path error:nil] fileType] isEqual:NSFileTypeRegular]) return NO;
    NSString* contents = SCReadHostsFile(path, NULL, NULL);
    if (!contents.length || [contents containsString:kHostFileBlockerSelfControlHeader]) return NO;

    // Automatic recovery of a marked file must not roll back another writer's edits.
    NSStringEncoding encoding;
    NSString *live = SCReadHostsFile(hostFilePath, &encoding, NULL);
    if (!live) return NO;
    if ([live containsString:kHostFileBlockerSelfControlHeader] || [live containsString:kHostFileBlockerSelfControlFooter]) {
        NSData *clean = [SCWithoutHostsBlock(live) dataUsingEncoding:encoding];
        if (![clean isEqualToData:[NSData dataWithContentsOfFile:path]]) return NO;
    }

    // A failed rename leaves both the live file and the recovery copy in place.
    if (rename(path.fileSystemRepresentation, hostFilePath.fileSystemRepresentation) != 0) return NO;
    return [self revertFileContentsToDisk] && ![self containsSelfControlBlock];
}

- (void)addSelfControlBlockHeader {
	[strLock lock];
	[newFileContents appendString: @"\n"];
	[newFileContents appendString: kHostFileBlockerSelfControlHeader];
	[newFileContents appendString: @"\n"];
	[strLock unlock];
}

- (void)addSelfControlBlockFooter {
	[strLock lock];
	[newFileContents appendString: kHostFileBlockerSelfControlFooter];
	[newFileContents appendString: @"\n"];
	[strLock unlock];
}

- (NSArray<NSString*>*)ruleStringsToBlockDomain:(NSString*)domainName {
    return @[
        [NSString stringWithFormat: @"0.0.0.0\t%@\n", domainName],
        [NSString stringWithFormat: @"::\t%@\n", domainName]
    ];
}

- (void)addRuleBlockingDomain:(NSString*)domainName {
	[strLock lock];
    NSArray<NSString*>* ruleStrings = [self ruleStringsToBlockDomain: domainName];
    for (NSString* ruleString in ruleStrings) {
        [newFileContents appendString: ruleString];
    }
	[strLock unlock];
}

- (BOOL)appendExistingBlockWithRuleForDomain:(NSString*)domainName {
    [strLock lock];
    NSRange footerLocation = [newFileContents rangeOfString: kHostFileBlockerSelfControlFooter];
    BOOL appended = NO;
    if (!newFileContents || footerLocation.location == NSNotFound) {
        // we can't append if a block isn't in the file already!
        NSLog(@"WARNING: can't append to host block because footer can't be found");
    } else {
        // combine the rule strings and insert em all at once to make the math easier
        NSArray<NSString*>* ruleStrings = [self ruleStringsToBlockDomain: domainName];

        NSMutableString* combinedRuleString = [NSMutableString string];
        for (NSString* ruleString in ruleStrings) {
            [combinedRuleString appendString: ruleString];
        }
                
        [newFileContents insertString: combinedRuleString atIndex: footerLocation.location];
        appended = YES;
    }
    [strLock unlock];
    return appended;
}

- (BOOL)containsSelfControlBlock {
	[strLock lock];

    BOOL ret = [newFileContents containsString:kHostFileBlockerSelfControlHeader];

	[strLock unlock];
	return ret;
}

- (BOOL)containsCompleteSelfControlBlock {
    [strLock lock];
    BOOL containsHeader = [newFileContents containsString:kHostFileBlockerSelfControlHeader];
    BOOL containsFooter = [newFileContents containsString:kHostFileBlockerSelfControlFooter];
    [strLock unlock];
    return containsHeader && containsFooter;
}

- (void)removeSelfControlBlock {
    [strLock lock];
    if ([newFileContents containsString:kHostFileBlockerSelfControlHeader])
        newFileContents = SCWithoutHostsBlock(newFileContents) ?: newFileContents;
    [strLock unlock];
}

@end
