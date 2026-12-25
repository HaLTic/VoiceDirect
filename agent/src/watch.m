// AppKit requires a main-thread run loop. Rust owns the networking and
// lifecycle.
#import <AppKit/AppKit.h>
#import <dispatch/dispatch.h>
#import <libproc.h>
#import <sys/proc_info.h>
#import <unistd.h>

typedef void (*Publish)(const uint32_t *, size_t);
@interface ClientObserver : NSObject
@property(nonatomic) Publish publish;
@property(nonatomic, strong)
    NSMutableDictionary<NSNumber *, dispatch_source_t> *events;
@property(nonatomic) BOOL scheduled;
- (void)refresh;
@end

@implementation ClientObserver
- (void)schedule {
  if (self.scheduled)
    return;
  self.scheduled = YES;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC),
                 dispatch_get_main_queue(), ^{
                   self.scheduled = NO;
                   [self refresh];
                 });
}
- (void)observeValueForKeyPath:(NSString *)key
                      ofObject:(id)obj
                        change:(NSDictionary *)change
                       context:(void *)ctx {
  dispatch_async(dispatch_get_main_queue(), ^{
    [self schedule];
  });
}
- (void)refresh {
  @autoreleasepool {
    NSMutableDictionary<NSString *, NSString *> *bundles =
        [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber *> *matches = [NSMutableSet set];
    NSArray<NSString *> *names =
        @[ @"Discord", @"Discord PTB", @"Discord Canary" ];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace
             .runningApplications) {
      NSString *name = app.executableURL.lastPathComponent;
      NSString *path = app.bundleURL.URLByResolvingSymlinksInPath.path;
      if (name == nil || path == nil || app.terminated ||
          app.processIdentifier <= 1)
        continue;
      if (![names containsObject:name] ||
          ![path.lastPathComponent
              isEqualToString:[name stringByAppendingString:@".app"]])
        continue;
      NSString *expected =
          [path stringByAppendingFormat:@"/Contents/MacOS/%@", name];
      if (![expected isEqualToString:app.executableURL
                                         .URLByResolvingSymlinksInPath.path])
        continue;
      [matches addObject:@(app.processIdentifier)];
      bundles[[path stringByAppendingString:@"/Contents/Frameworks/"]] = name;
    }
    // Electron helpers need not appear in runningApplications. Inspect
    // executable paths on lifecycle events only, never process arguments or
    // environments.
    if (bundles.count) {
      int n = proc_listallpids(NULL, 0);
      if (n > 0 && n < 1000000) {
        int cap = (n + 128) * (int)sizeof(pid_t);
        NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)cap];
        pid_t *pids = data.mutableBytes;
        int count = proc_listallpids(pids, cap);
        for (int i = 0; i < count && i < n + 128; ++i) {
          char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
          if (pids[i] <= 1 || proc_pidpath(pids[i], path, sizeof path) <= 0)
            continue;
          NSString *full = [NSString stringWithUTF8String:path];
          for (NSString *root in bundles) {
            if (![full hasPrefix:root] ||
                ![full containsString:@".app/Contents/MacOS/"])
              continue;
            NSString *helper =
                [bundles[root] stringByAppendingString:@" Helper"];
            if (![full.lastPathComponent isEqualToString:helper] &&
                ![full.lastPathComponent
                    hasPrefix:[helper stringByAppendingString:@" ("]])
              continue;
            struct proc_bsdinfo info;
            if (proc_pidinfo(pids[i], PROC_PIDTBSDINFO, 0, &info,
                             sizeof info) == sizeof info &&
                info.pbi_uid == getuid())
              [matches addObject:@(pids[i])];
          }
        }
      }
    }
    for (NSNumber *pid in self.events.allKeys) {
      if (![matches containsObject:pid]) {
        dispatch_source_cancel(self.events[pid]);
        [self.events removeObjectForKey:pid];
      }
    }
    NSMutableData *out = [NSMutableData data];
    for (NSNumber *pid in matches) {
      uint32_t value = pid.unsignedIntValue;
      [out appendBytes:&value length:sizeof value];
      if (self.events[pid])
        continue;
      dispatch_source_t src = dispatch_source_create(
          DISPATCH_SOURCE_TYPE_PROC, value,
          DISPATCH_PROC_FORK | DISPATCH_PROC_EXEC | DISPATCH_PROC_EXIT,
          dispatch_get_main_queue());
      if (src) {
        self.events[pid] = src;
        __weak ClientObserver *weakSelf = self;
        dispatch_source_set_event_handler(src, ^{
          [weakSelf schedule];
        });
        dispatch_resume(src);
      }
    }
    self.publish(out.bytes, out.length / sizeof(uint32_t));
  }
}
@end

void observe_discord(Publish publish) {
  @autoreleasepool {
    ClientObserver *watcher = [ClientObserver new];
    watcher.publish = publish;
    watcher.events = [NSMutableDictionary dictionary];
    [NSWorkspace.sharedWorkspace addObserver:watcher
                                  forKeyPath:@"runningApplications"
                                     options:0
                                     context:NULL];
    [watcher refresh];
    NSMachPort *keepAlive = [NSMachPort new];
    [[NSRunLoop mainRunLoop] addPort:keepAlive forMode:NSDefaultRunLoopMode];
    [[NSRunLoop mainRunLoop] run];
    [NSWorkspace.sharedWorkspace removeObserver:watcher
                                     forKeyPath:@"runningApplications"];
  }
}
