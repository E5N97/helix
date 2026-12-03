//
//  HelixArchive.m
//  Helix
//

#import "HelixArchive.h"
#include <limits.h>
#include <stdlib.h>
#include "../../LiveContainerSwiftUI/Utilities/archive.h"
#include "../../LiveContainerSwiftUI/Utilities/archive_entry.h"

/// Resolves `path` (relative, '/'-separated) against `base` components. Returns nil for absolute paths and for
/// paths whose ".." would climb above the first `floor` components (the destination folder).
static NSArray<NSString *> *_Nullable HelixContained(NSArray<NSString *> *base, NSUInteger floor, NSString *path) {
    if (path.length == 0 || [path hasPrefix:@"/"]) return nil;
    NSMutableArray<NSString *> *parts = [base mutableCopy];
    for (NSString *part in [path componentsSeparatedByString:@"/"]) {
        if (part.length == 0 || [part isEqualToString:@"."]) continue;
        if ([part isEqualToString:@".."]) {
            if (parts.count <= floor) return nil;
            [parts removeLastObject];
        } else {
            [parts addObject:part];
        }
    }
    return parts;
}

static int HelixCopyData(struct archive *ar, struct archive *aw, NSProgress *progress) {
    const void *buff;
    size_t size;
    la_int64_t offset;
    for (;;) {
        int r = archive_read_data_block(ar, &buff, &size, &offset);
        if (r == ARCHIVE_EOF) return ARCHIVE_OK;
        if (r < ARCHIVE_WARN) return r;
        r = archive_write_data_block(aw, buff, size, offset);
        if (r < ARCHIVE_WARN) return r;
        progress.completedUnitCount += size;
    }
}

int helix_extract(NSString *archivePath, NSString *destination, NSProgress *progress) {
    struct archive *a;
    struct archive_entry *entry;
    int r;

    // Pass 1: total size for the progress bar, and a first read of every header.
    a = archive_read_new();
    archive_read_support_format_all(a);
    archive_read_support_filter_all(a);
    if (archive_read_open_filename(a, archivePath.fileSystemRepresentation, 10240) != ARCHIVE_OK) {
        archive_read_free(a);
        return 1;
    }
    while ((r = archive_read_next_header(a, &entry)) != ARCHIVE_EOF) {
        if (r < ARCHIVE_WARN) { archive_read_free(a); return 1; }
        progress.totalUnitCount += archive_entry_size(entry);
    }
    archive_read_free(a);

    // Pass 2: extract. Permissions and times are kept (app binaries need their exec bit); ACLs and file flags are
    // not, so an archive can't leave files Helix is unable to delete. libarchive's own checks refuse writing through
    // a symlink and any path with "..", on top of the containment check below.
    a = archive_read_new();
    archive_read_support_format_all(a);
    archive_read_support_filter_all(a);
    if (archive_read_open_filename(a, archivePath.fileSystemRepresentation, 10240) != ARCHIVE_OK) {
        archive_read_free(a);
        return 1;
    }
    struct archive *ext = archive_write_disk_new();
    archive_write_disk_set_options(ext, ARCHIVE_EXTRACT_TIME | ARCHIVE_EXTRACT_PERM |
                                        ARCHIVE_EXTRACT_SECURE_SYMLINKS | ARCHIVE_EXTRACT_SECURE_NODOTDOT);
    archive_write_disk_set_standard_lookup(ext);

    // The real path: libarchive's symlink check also refuses links above the destination, such as /var on iOS.
    char real[PATH_MAX];
    if (!realpath(destination.fileSystemRepresentation, real)) { archive_read_free(a); archive_write_free(ext); return 3; }
    NSArray<NSString *> *root = [NSFileManager.defaultManager stringWithFileSystemRepresentation:real length:strlen(real)].pathComponents;
    int result = 0;
    while ((r = archive_read_next_header(a, &entry)) != ARCHIVE_EOF) {
        if (r < ARCHIVE_WARN) { result = 1; break; }

        const char *rawName = archive_entry_pathname(entry);
        NSString *name = rawName ? [NSString stringWithUTF8String:rawName] : nil;
        NSArray<NSString *> *target = name ? HelixContained(root, root.count, name) : nil;
        if (!target || target.count <= root.count) {
            // ".", the destination itself, needs no entry; anything else outside it is refused.
            if (target && target.count == root.count) continue;
            result = 2; break;
        }
        archive_entry_set_pathname(entry, [NSString pathWithComponents:target].fileSystemRepresentation);

        // A hard link must point inside too; it's rewritten to its full path like the entry itself.
        const char *rawLink = archive_entry_hardlink(entry);
        if (rawLink) {
            NSArray<NSString *> *link = HelixContained(root, root.count, [NSString stringWithUTF8String:rawLink] ?: @"");
            if (!link || link.count <= root.count) { result = 2; break; }
            archive_entry_set_hardlink(entry, [NSString pathWithComponents:link].fileSystemRepresentation);
        }
        // A symlink may only point at something inside, resolved from the folder it sits in.
        const char *rawSymlink = archive_entry_symlink(entry);
        if (rawSymlink) {
            NSArray<NSString *> *folder = [target subarrayWithRange:NSMakeRange(0, target.count - 1)];
            NSArray<NSString *> *resolved = HelixContained(folder, root.count, [NSString stringWithUTF8String:rawSymlink] ?: @"");
            if (!resolved) {
                result = 2; break;
            }
        }

        if (archive_write_header(ext, entry) < ARCHIVE_WARN) { result = 3; break; }
        if (archive_entry_size(entry) > 0 && HelixCopyData(a, ext, progress) < ARCHIVE_WARN) { result = 3; break; }
        if (archive_write_finish_entry(ext) < ARCHIVE_WARN) { result = 3; break; }
    }
    archive_read_free(a);
    if (archive_write_close(ext) < ARCHIVE_WARN && result == 0) result = 3;
    archive_write_free(ext);
    return result;
}
