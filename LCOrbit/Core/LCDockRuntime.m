#import "LCDockRuntime.h"
#import "LCDockMultitaskAdapter.h"
#import "LCOrbitMultitask.h"

#import <dispatch/dispatch.h>
#import <math.h>

static NSString *const LCDockRecentKey = @"box.dock.recent.v1";
static NSString *const LCDockHiddenKey = @"box.dock.hidden.v1";
static NSString *const LCDockOrderKey = @"box.dock.order.v1";
static NSString *const LCDockRuntimeErrorDomain = @"LCDockRuntime";
static const NSUInteger LCDockRecentLimit = 24;

static NSString * _Nullable LCDockString(id value) {
    return [value isKindOfClass:NSString.class] ? (NSString *)value : nil;
}

static BOOL LCDockBool(id value) {
    if ([value isKindOfClass:NSNumber.class]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:NSString.class]) return [(NSString *)value boolValue];
    return NO;
}

static double LCDockTimestamp(id value) {
    if (![value isKindOfClass:NSNumber.class]) return 0;
    double timestamp = [(NSNumber *)value doubleValue];
    return isfinite(timestamp) ? timestamp : 0;
}

static BOOL LCDockIsBuiltin(NSDictionary *task) {
    if (![task isKindOfClass:NSDictionary.class]) return YES;
    if (LCDockBool(task[@"builtin"])) return YES;
    if ([LCDockString(task[@"identity"]) hasPrefix:@"builtin/"]) return YES;
    if ([LCDockString(task[@"uuid"]) isEqualToString:@"builtin"]) return YES;
    if ([LCDockString(task[@"path"]) isEqualToString:@"builtinSideStore"]) return YES;
    return NO;
}

static BOOL LCDockFail(NSError **error, NSString *message) {
    if (error) {
        *error = [NSError errorWithDomain:LCDockRuntimeErrorDomain
                                     code:1
                                 userInfo:@{NSLocalizedDescriptionKey: message}];
    }
    return NO;
}

static NSArray<NSString *> *LCDockUUIDList(NSUserDefaults *defaults, NSString *key) {
    id stored = [defaults objectForKey:key];
    if (![stored isKindOfClass:NSArray.class]) return @[];

    NSMutableArray<NSString *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (id value in (NSArray *)stored) {
        NSString *uuid = LCDockString(value);
        if (!uuid.length || [uuid isEqualToString:@"builtin"] ||
            [seen containsObject:uuid]) {
            continue;
        }
        [seen addObject:uuid];
        [result addObject:uuid];
    }
    return [result copy];
}

static NSDictionary<NSString *, id> *LCDockRecord(NSString *title,
                                                  NSString *uuid,
                                                  NSString *folder,
                                                  NSString *path,
                                                  double lastSeen,
                                                  BOOL running,
                                                  BOOL active) {
    return @{
        @"title": title,
        @"uuid": uuid,
        @"folder": folder,
        @"path": path,
        @"lastSeen": @(lastSeen),
        @"running": @(running),
        @"active": @(active),
    };
}

static NSArray<NSDictionary *> *LCDockLoadRecent(NSUserDefaults *defaults) {
    NSData *data = [defaults dataForKey:LCDockRecentKey];
    if (!data.length) return @[];

    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![object isKindOfClass:NSArray.class]) return @[];

    NSMutableArray<NSDictionary *> *records = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *indexByUUID = [NSMutableDictionary dictionary];
    for (id value in (NSArray *)object) {
        if (![value isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *stored = (NSDictionary *)value;
        NSString *uuid = LCDockString(stored[@"uuid"]);
        if (!uuid.length || LCDockIsBuiltin(stored)) continue;

        NSString *path = LCDockString(stored[@"path"]) ?: @"";
        NSString *folder = LCDockString(stored[@"folder"]) ?: @"";
        NSString *title = LCDockString(stored[@"title"]);
        if (!title.length) title = path.length ? path : uuid;
        double lastSeen = LCDockTimestamp(stored[@"lastSeen"]);
        BOOL running = LCDockBool(stored[@"running"]);
        BOOL active = running && LCDockBool(stored[@"active"]);
        NSDictionary *record = LCDockRecord(title, uuid, folder, path, lastSeen, running, active);

        NSNumber *existingIndex = indexByUUID[uuid];
        if (existingIndex) {
            NSUInteger index = existingIndex.unsignedIntegerValue;
            double existingLastSeen = LCDockTimestamp(records[index][@"lastSeen"]);
            if (lastSeen > existingLastSeen) records[index] = record;
        } else {
            indexByUUID[uuid] = @(records.count);
            [records addObject:record];
        }
    }

    NSArray<NSDictionary *> *sorted =
        [records sortedArrayWithOptions:NSSortStable
                      usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double ta = LCDockTimestamp(a[@"lastSeen"]);
        double tb = LCDockTimestamp(b[@"lastSeen"]);
        if (ta > tb) return NSOrderedAscending;
        if (ta < tb) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    if (sorted.count > LCDockRecentLimit) {
        sorted = [sorted subarrayWithRange:NSMakeRange(0, LCDockRecentLimit)];
    }
    return sorted;
}

@interface LCDockRuntime ()
@property (nonatomic, copy) NSArray<NSDictionary *> *runningTaskSnapshots;
@property (nonatomic, copy) NSArray<NSDictionary *> *recentRecords;
@property (nonatomic, copy) NSArray<NSString *> *hiddenUUIDs;
@property (nonatomic, copy) NSArray<NSString *> *orderedUUIDs;
@end

@implementation LCDockRuntime

+ (instancetype)sharedRuntime {
    static LCDockRuntime *runtime;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        runtime = [[self alloc] init];
    });
    return runtime;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        _runningTaskSnapshots = @[];
        _recentRecords = LCDockLoadRecent(defaults);
        _hiddenUUIDs = LCDockUUIDList(defaults, LCDockHiddenKey);
        _orderedUUIDs = LCDockUUIDList(defaults, LCDockOrderKey);
    }
    return self;
}

- (NSArray<NSDictionary *> *)sortedTasks:(NSArray<NSDictionary *> *)tasks {
    if (tasks.count < 2 || self.orderedUUIDs.count == 0) return [tasks copy];

    NSMutableDictionary<NSString *, NSNumber *> *orderIndex =
        [NSMutableDictionary dictionaryWithCapacity:self.orderedUUIDs.count];
    for (NSUInteger i = 0; i < self.orderedUUIDs.count; i++) {
        NSString *uuid = self.orderedUUIDs[i];
        if (!orderIndex[uuid]) orderIndex[uuid] = @(i);
    }
    NSMutableDictionary<NSString *, NSNumber *> *originalIndex =
        [NSMutableDictionary dictionaryWithCapacity:tasks.count];
    for (NSUInteger i = 0; i < tasks.count; i++) {
        NSString *uuid = LCDockString(tasks[i][@"uuid"]);
        if (uuid.length && !originalIndex[uuid]) originalIndex[uuid] = @(i);
    }

    return [tasks sortedArrayWithOptions:NSSortStable
                        usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSString *uuidA = LCDockString(a[@"uuid"]) ?: @"";
        NSString *uuidB = LCDockString(b[@"uuid"]) ?: @"";
        NSNumber *rankA = orderIndex[uuidA];
        NSNumber *rankB = orderIndex[uuidB];
        if (rankA && rankB) {
            NSUInteger ia = rankA.unsignedIntegerValue;
            NSUInteger ib = rankB.unsignedIntegerValue;
            if (ia < ib) return NSOrderedAscending;
            if (ia > ib) return NSOrderedDescending;
        } else if (rankA) {
            return NSOrderedAscending;
        } else if (rankB) {
            return NSOrderedDescending;
        }

        NSNumber *indexA = originalIndex[uuidA];
        NSNumber *indexB = originalIndex[uuidB];
        NSUInteger ia = indexA ? indexA.unsignedIntegerValue : NSUIntegerMax;
        NSUInteger ib = indexB ? indexB.unsignedIntegerValue : NSUIntegerMax;
        if (ia < ib) return NSOrderedAscending;
        if (ia > ib) return NSOrderedDescending;
        return NSOrderedSame;
    }];
}

- (NSArray<NSDictionary *> *)visibleRunningTasks {
    NSSet<NSString *> *hidden = [NSSet setWithArray:self.hiddenUUIDs];
    NSMutableArray<NSDictionary *> *visible =
        [NSMutableArray arrayWithCapacity:self.runningTaskSnapshots.count];
    for (NSDictionary *task in self.runningTaskSnapshots) {
        NSString *uuid = LCDockString(task[@"uuid"]);
        if (uuid.length && ![hidden containsObject:uuid]) [visible addObject:task];
    }
    return [self sortedTasks:visible];
}

- (NSArray<NSDictionary *> *)recentTasks {
    NSSet<NSString *> *hidden = [NSSet setWithArray:self.hiddenUUIDs];
    NSMutableArray<NSDictionary *> *visible =
        [NSMutableArray arrayWithCapacity:self.recentRecords.count];
    for (NSDictionary *record in self.recentRecords) {
        NSString *uuid = LCDockString(record[@"uuid"]);
        if (uuid.length && ![hidden containsObject:uuid]) [visible addObject:record];
    }
    return [self sortedTasks:visible];
}

- (void)refresh {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSData *previousData = [defaults dataForKey:LCDockRecentKey];
    NSArray<NSDictionary *> *stored = LCDockLoadRecent(defaults);
    self.hiddenUUIDs = LCDockUUIDList(defaults, LCDockHiddenKey);
    self.orderedUUIDs = LCDockUUIDList(defaults, LCDockOrderKey);

    id rawSnapshots = [LCDockMultitaskAdapter dockTaskSnapshots];
    NSArray *snapshots = [rawSnapshots isKindOfClass:NSArray.class] ? (NSArray *)rawSnapshots : @[];
    NSMutableArray<NSDictionary *> *live = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSDictionary *> *liveByUUID = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *livePosition = [NSMutableDictionary dictionary];
    for (id value in snapshots) {
        if (![value isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *task = (NSDictionary *)value;
        NSString *uuid = LCDockString(task[@"uuid"]);
        if (!uuid.length || LCDockIsBuiltin(task)) continue;

        NSDictionary *snapshot = [task copy];
        NSDictionary *existing = liveByUUID[uuid];
        if (existing) {
            if (!LCDockBool(existing[@"active"]) && LCDockBool(snapshot[@"active"])) {
                NSUInteger position = livePosition[uuid].unsignedIntegerValue;
                live[position] = snapshot;
                liveByUUID[uuid] = snapshot;
            }
            continue;
        }
        liveByUUID[uuid] = snapshot;
        livePosition[uuid] = @(live.count);
        [live addObject:snapshot];
    }
    self.runningTaskSnapshots = [live copy];

    NSMutableArray<NSDictionary *> *merged = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSDictionary *old in stored) {
        NSString *uuid = LCDockString(old[@"uuid"]);
        if (!uuid.length || [seen containsObject:uuid]) continue;
        [seen addObject:uuid];

        NSString *oldTitle = LCDockString(old[@"title"]) ?: @"";
        NSString *oldFolder = LCDockString(old[@"folder"]) ?: @"";
        NSString *oldPath = LCDockString(old[@"path"]) ?: @"";
        double lastSeen = LCDockTimestamp(old[@"lastSeen"]);
        NSDictionary *task = liveByUUID[uuid];
        if (task) {
            NSString *title = LCDockString(task[@"title"]);
            if (!title.length) title = oldTitle;
            NSString *folder = LCDockString(task[@"folder"]);
            if (!folder.length) folder = oldFolder;
            NSString *path = LCDockString(task[@"path"]);
            if (!path.length) path = oldPath;
            if (!title.length) title = path.length ? path : uuid;

            BOOL wasRunning = LCDockBool(old[@"running"]);
            BOOL wasActive = wasRunning && LCDockBool(old[@"active"]);
            BOOL isActive = LCDockBool(task[@"active"]);
            if (!wasRunning || (isActive && !wasActive)) {
                lastSeen = [[NSDate date] timeIntervalSince1970];
            }
            [merged addObject:LCDockRecord(title, uuid, folder, path, lastSeen, YES, isActive)];
        } else {
            NSString *title = oldTitle.length ? oldTitle : (oldPath.length ? oldPath : uuid);
            [merged addObject:LCDockRecord(title, uuid, oldFolder, oldPath, lastSeen, NO, NO)];
        }
    }

    for (NSDictionary *task in live) {
        NSString *uuid = LCDockString(task[@"uuid"]);
        if (!uuid.length || [seen containsObject:uuid]) continue;
        [seen addObject:uuid];

        NSString *path = LCDockString(task[@"path"]) ?: @"";
        NSString *folder = LCDockString(task[@"folder"]) ?: @"";
        NSString *title = LCDockString(task[@"title"]);
        if (!title.length) title = path.length ? path : uuid;
        BOOL active = LCDockBool(task[@"active"]);
        double lastSeen = [[NSDate date] timeIntervalSince1970];
        [merged addObject:LCDockRecord(title, uuid, folder, path, lastSeen, YES, active)];
    }

    NSArray<NSDictionary *> *sorted =
        [merged sortedArrayWithOptions:NSSortStable
                      usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double ta = LCDockTimestamp(a[@"lastSeen"]);
        double tb = LCDockTimestamp(b[@"lastSeen"]);
        if (ta > tb) return NSOrderedAscending;
        if (ta < tb) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    if (sorted.count > LCDockRecentLimit) {
        sorted = [sorted subarrayWithRange:NSMakeRange(0, LCDockRecentLimit)];
    }
    self.recentRecords = sorted;

    NSData *data = [NSJSONSerialization dataWithJSONObject:sorted
                                                   options:NSJSONWritingSortedKeys
                                                     error:nil];
    if (data && ![data isEqualToData:previousData]) {
        [defaults setObject:data forKey:LCDockRecentKey];
    }
}

- (BOOL)activateTask:(NSDictionary *)task error:(NSError **)error {
    if (error) *error = nil;
    BOOL ok = [LCDockMultitaskAdapter activateDockTask:task error:error];
    if (!ok && error && !*error) LCDockFail(error, @"无法激活任务。");
    [self refresh];
    return ok;
}

- (BOOL)closeTask:(NSDictionary *)task error:(NSError **)error {
    if (error) *error = nil;
    BOOL ok = [LCDockMultitaskAdapter closeDockTask:task error:error];
    if (!ok && error && !*error) LCDockFail(error, @"无法关闭任务。");
    [self refresh];
    return ok;
}

- (BOOL)restartTaskForRecord:(NSDictionary *)record error:(NSError **)error {
    if (error) *error = nil;
    if (![record isKindOfClass:NSDictionary.class] || LCDockIsBuiltin(record)) {
        return LCDockFail(error, @"任务记录无效，无法重启。");
    }

    NSString *uuid = LCDockString(record[@"uuid"]);
    NSString *path = LCDockString(record[@"path"]);
    NSString *folder = LCDockString(record[@"folder"]);
    if (!uuid.length || !path.length || !folder.length) {
        return LCDockFail(error, @"任务记录缺少 uuid、path 或 folder，无法重启。");
    }

    NSString *title = LCDockString(record[@"title"]);
    if (!title.length) title = path;
    NSMutableDictionary<NSString *, id> *guest = [NSMutableDictionary dictionary];
    guest[@"title"] = title;
    guest[@"uuid"] = uuid;
    guest[@"path"] = path;
    guest[@"folder"] = folder;
    guest[@"launchable"] = @YES;
    guest[@"builtin"] = @NO;
    NSString *identity = LCDockString(record[@"identity"]);
    if (identity.length) guest[@"identity"] = identity;

    BOOL ok = [LCOrbitMultitask launchGuest:guest error:error];
    if (!ok && error && !*error) LCDockFail(error, @"无法重启任务。");
    [self refresh];
    return ok;
}

- (void)hideUUID:(NSString *)uuid {
    if (![uuid isKindOfClass:NSString.class] || !uuid.length ||
        [uuid isEqualToString:@"builtin"]) {
        return;
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableArray<NSString *> *hidden =
        [LCDockUUIDList(defaults, LCDockHiddenKey) mutableCopy];
    if (![hidden containsObject:uuid]) [hidden addObject:uuid];
    self.hiddenUUIDs = [hidden copy];
    [defaults setObject:self.hiddenUUIDs forKey:LCDockHiddenKey];
}

- (void)restoreHidden {
    self.hiddenUUIDs = @[];
    [NSUserDefaults.standardUserDefaults setObject:self.hiddenUUIDs forKey:LCDockHiddenKey];
}

- (void)moveTaskFromIndex:(NSInteger)from toIndex:(NSInteger)to {
    NSArray<NSDictionary *> *visible = [self recentTasks];
    NSInteger count = (NSInteger)visible.count;
    if (from < 0 || to < 0 || from >= count || to >= count || from == to) return;

    NSMutableArray<NSString *> *moved = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    for (NSDictionary *record in visible) {
        NSString *uuid = LCDockString(record[@"uuid"]);
        if (uuid.length) [moved addObject:uuid];
    }
    if ((NSInteger)moved.count != count) return;

    NSString *movingUUID = moved[(NSUInteger)from];
    [moved removeObjectAtIndex:(NSUInteger)from];
    [moved insertObject:movingUUID atIndex:(NSUInteger)to];

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableArray<NSString *> *order =
        [LCDockUUIDList(defaults, LCDockOrderKey) mutableCopy];
    NSSet<NSString *> *visibleUUIDs = [NSSet setWithArray:moved];
    for (NSString *uuid in moved) {
        if (![order containsObject:uuid]) [order addObject:uuid];
    }

    NSUInteger cursor = 0;
    for (NSUInteger i = 0; i < order.count && cursor < moved.count; i++) {
        if ([visibleUUIDs containsObject:order[i]]) order[i] = moved[cursor++];
    }
    self.orderedUUIDs = [order copy];
    [defaults setObject:self.orderedUUIDs forKey:LCDockOrderKey];
}

@end
