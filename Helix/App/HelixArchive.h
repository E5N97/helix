//
//  HelixArchive.h
//  Helix
//
//  Helix's own archive extractor (IPAs and save backups). Unlike LiveContainer's extract(), it refuses entries
//  that would land outside the destination, directly or through a link, and it reports a failed extraction.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 0 when every entry was extracted. Otherwise nothing should be trusted: the destination may hold part of it.
/// 1: the archive couldn't be read or was cut short. 2: an entry tried to leave the destination folder.
/// 3: an entry couldn't be written.
extern int helix_extract(NSString *archivePath, NSString *destination, NSProgress *_Nullable progress);

NS_ASSUME_NONNULL_END
