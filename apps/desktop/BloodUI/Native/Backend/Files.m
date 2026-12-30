#import <Foundation/Foundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <sys/file.h>
#include <fcntl.h>
#include <unistd.h>

static NSString *fileName(const uint8_t *p, size_t n) {
    if (!n || memchr(p, 0, n)) return nil;
    return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
}

// SQLite WAL requires local shared memory and stable sidecars.
bool dp_local_volume(const uint8_t *p, size_t n) {
    NSString *path = fileName(p, n);
    struct statfs info;
    if (!path || statfs(path.fileSystemRepresentation, &info) ||
        !(info.f_flags & MNT_LOCAL) || strcmp(info.f_fstypename, "apfs")) return false;
    if ([path containsString:@"/Library/CloudStorage/"] ||
        [path containsString:@"/Library/Mobile Documents/"]) return false;
    NSURL *url = [NSURL fileURLWithPath:path isDirectory:YES];
    NSNumber *internal = nil;
    return [url getResourceValue:&internal forKey:NSURLVolumeIsInternalKey error:nil] &&
           internal.boolValue && ![NSFileManager.defaultManager isUbiquitousItemAtURL:url];
}

int64_t dp_disk_stat(const uint8_t *p, size_t n, int64_t *info, size_t count) {
    NSString *name = fileName(p, n);
    if (!name || count != 6) return -1;
    struct stat st;
    if (lstat(name.fileSystemRepresentation, &st)) return errno == ENOENT ? 0 : -1;
    info[0] = st.st_dev;
    info[1] = st.st_ino;
    info[2] = st.st_size;
    info[3] = st.st_nlink;
    info[4] = st.st_mtimespec.tv_sec;
    info[5] = st.st_mtimespec.tv_nsec;
    return S_ISDIR(st.st_mode) ? 1 : S_ISREG(st.st_mode) ? 2 : S_ISLNK(st.st_mode) ? 3 : 4;
}

size_t dp_disk_value(uint64_t op, const uint8_t *p, size_t n, uint8_t *out, size_t cap) {
    @autoreleasepool {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *path = fileName(p, n);
        NSString *result = nil;
        NSData *data = nil;
        switch (op) {
            case 0: result = path.stringByResolvingSymlinksInPath; break;
            case 1: result = path.stringByStandardizingPath; break;
            case 2: result = [fm URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask
                                appropriateForURL:nil create:YES error:nil].URLByResolvingSymlinksInPath.path; break;
            case 3: result = fm.temporaryDirectory.URLByResolvingSymlinksInPath.path; break;
            case 4: result = [UTType typeWithFilenameExtension:path.pathExtension].preferredMIMEType
                             ?: @"application/octet-stream"; break;
            case 5: result = [path stringByApplyingTransform:@"NFC" reverse:NO]; break;
            case 6: {
                NSArray *files = [fm contentsOfDirectoryAtPath:path error:nil];
                if (files) data = [NSJSONSerialization dataWithJSONObject:files options:0 error:nil];
                break;
            }
            case 7: result = NSBundle.mainBundle.bundlePath; break;
            case 8: result = path.lowercaseString; break;
            case 9: result = [NSProcessInfo.processInfo.arguments containsObject:path] ? @"1" : @"0"; break;
            case 11: result = [path stringByApplyingTransform:@"NFD" reverse:NO]; break;
            case 10: {
                char physical[PATH_MAX];
                if (path && realpath(path.fileSystemRepresentation, physical))
                    result = [fm stringWithFileSystemRepresentation:physical length:strlen(physical)];
                break;
            }
            default: return SIZE_MAX;
        }
        if (!data) data = [result dataUsingEncoding:NSUTF8StringEncoding];
        if (!data) return SIZE_MAX;
        if (data.length <= cap && data.length) memcpy(out, data.bytes, data.length);
        return data.length;
    }
}

bool dp_disk_change(uint64_t op, const uint8_t *p, size_t n, const uint8_t *q, size_t m) {
    NSString *path = fileName(p, n);
    if (!path) return false;
    NSFileManager *fm = NSFileManager.defaultManager;
    switch (op) {
        case 0: return !mkdir(path.fileSystemRepresentation, 0700);
        case 1: return !unlink(path.fileSystemRepresentation);
        case 2: return [fm removeItemAtPath:path error:nil];
        case 3: {
            NSString *target = fileName(q, m);
            return target && [fm moveItemAtPath:path toPath:target error:nil];
        }
        case 4: return [[NSData dataWithBytesNoCopy:(void *)q length:m freeWhenDone:NO]
                         writeToFile:path options:NSDataWritingAtomic error:nil];
        case 5: return [fm copyItemAtPath:path toPath:fileName(q, m) error:nil];
    }
    return false;
}

int64_t dp_disk_open(const uint8_t *p, size_t n, uint64_t mode) {
    NSString *path = fileName(p, n);
    if (!path) return -1;
    int flags = mode == 3 ? O_RDONLY | O_DIRECTORY : mode == 1 ? O_WRONLY | O_CREAT | O_EXCL : mode == 2 ? O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK : O_RDONLY;
    int fd = open(path.fileSystemRepresentation, flags | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) return -1;
    if (mode == 3) {
        if (!flock(fd, LOCK_EX | LOCK_NB)) return fd;
        close(fd);
        return -1;
    }
    struct stat st;
    if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_nlink == 1) return fd;
    close(fd);
    return -1;
}

int64_t dp_disk_read(int64_t fd, uint8_t *bytes, size_t n) {
    ssize_t result;
    do { result = read((int)fd, bytes, n); } while (result < 0 && errno == EINTR);
    return result;
}

bool dp_disk_write(int64_t fd, const uint8_t *bytes, size_t n) {
    while (n) {
        ssize_t count = write((int)fd, bytes, n);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return false;
        bytes += count;
        n -= count;
    }
    return true;
}

bool dp_disk_close(int64_t fd, bool sync) {
    bool ok = !sync || !fsync((int)fd);
    return !close((int)fd) && ok;
}
