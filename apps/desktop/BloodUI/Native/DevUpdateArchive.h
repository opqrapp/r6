#import <Foundation/Foundation.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>

// Keep the directory and inode open until the next candidate replaces this one.
// Only a verified download acquires a .zip name. Never replace another file.
@interface HGPreviewArchive : NSObject {
    int _directory, _fd;
    struct stat _sealed;
    NSURL *_folder;
    NSString *_name;
    BOOL _published;
}
- (instancetype)initWithCache:(NSURL *)root identifier:(NSString *)identifier build:(NSString *)build;
- (BOOL)append:(NSData *)data;
- (NSURL *)seal:(NSUInteger)length;
- (BOOL)publish;
- (NSURL *)verifiedURL;
@end

@implementation HGPreviewArchive
static BOOL ownedDirectory(int fd) {
    struct stat s;
    return fd >= 0 && !fstat(fd, &s) && S_ISDIR(s.st_mode) && s.st_uid == geteuid() && !(s.st_mode & 0022);
}

- (instancetype)initWithCache:(NSURL *)root identifier:(NSString *)identifier build:(NSString *)build {
    self = [super init];
    if (!self) return nil;
    _fd = _directory = -1;
    if (!root.isFileURL || ![identifier hasPrefix:@"com.opqrapp.r6.dev"] ||
        [identifier containsString:@"/"] || !build.length || [build containsString:@"/"]) return nil;
    int flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC;
    _directory = open(root.fileSystemRepresentation, flags);
    if (!ownedDirectory(_directory)) return nil;
    _folder = root;
    for (NSString *child in @[identifier, @"Downloads"]) {
        const char *path = child.fileSystemRepresentation;
        if (mkdirat(_directory, path, 0700) && errno != EEXIST) return nil;
        int next = openat(_directory, path, flags);
        close(_directory);
        _directory = next;
        if (!ownedDirectory(_directory)) return nil;
        _folder = [_folder URLByAppendingPathComponent:child isDirectory:YES];
    }
    _name = [NSString stringWithFormat:@".dotbeam-beta-%@-%@.part", build, NSUUID.UUID.UUIDString];
    _fd = openat(_directory, _name.fileSystemRepresentation, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
    return _fd < 0 ? nil : self;
}

- (BOOL)append:(NSData *)data {
    const uint8_t *bytes = data.bytes;
    NSUInteger offset = 0;
    while (offset < data.length) {
        ssize_t n = write(_fd, bytes + offset, data.length - offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return NO;
        offset += (NSUInteger)n;
    }
    return YES;
}

static BOOL sameFile(struct stat a, struct stat b) {
    return a.st_dev == b.st_dev && a.st_ino == b.st_ino && S_ISREG(b.st_mode) &&
           b.st_uid == geteuid() && b.st_nlink == 1;
}

static BOOL changedTime(struct timespec a, struct timespec b) {
    return a.tv_sec != b.tv_sec || a.tv_nsec != b.tv_nsec;
}

- (BOOL)unchanged {
    struct stat current;
    if (fstat(_fd, &current) || !sameFile(_sealed, current) || current.st_size != _sealed.st_size ||
        changedTime(current.st_mtimespec, _sealed.st_mtimespec) ||
        changedTime(current.st_ctimespec, _sealed.st_ctimespec)) return NO;
    NSURL *url = [_folder URLByAppendingPathComponent:_name];
    int check = open(url.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK);
    if (check < 0) return NO;
    struct stat target;
    BOOL valid = !fstat(check, &target) && sameFile(current, target);
    close(check);
    return valid;
}

- (NSURL *)seal:(NSUInteger)length {
    if (fstat(_fd, &_sealed) || _sealed.st_size != (off_t)length || ![self unchanged]) return nil;
    return [_folder URLByAppendingPathComponent:_name];
}

- (BOOL)publish {
    if (_published || ![self unchanged]) return NO;
    NSString *final = [[[_name substringFromIndex:1] stringByDeletingPathExtension] stringByAppendingPathExtension:@"zip"];
    if (renameatx_np(_directory, _name.fileSystemRepresentation, _directory, final.fileSystemRepresentation,
                     RENAME_EXCL)) return NO;
    _name = final;
    struct stat renamed;
    if (fstat(_fd, &renamed) || renamed.st_size != _sealed.st_size ||
        changedTime(renamed.st_mtimespec, _sealed.st_mtimespec)) return NO;
    _sealed = renamed; // rename changes ctime.
    _published = [self unchanged];
    return _published;
}

- (NSURL *)verifiedURL {
    return _published && [self unchanged] ? [_folder URLByAppendingPathComponent:_name] : nil;
}

- (void)dealloc {
    if (_fd >= 0) {
        struct stat file, entry;
        // The cache belongs to this session only while the published file is
        // still at its original path with the exact metadata we verified.
        if ((!_published || [self unchanged]) && !fstat(_fd, &file) &&
            !fstatat(_directory, _name.fileSystemRepresentation, &entry, AT_SYMLINK_NOFOLLOW) && sameFile(file, entry)) {
            unlinkat(_directory, _name.fileSystemRepresentation, 0);
        }
        close(_fd);
    }
    if (_directory >= 0) close(_directory);
}
@end
