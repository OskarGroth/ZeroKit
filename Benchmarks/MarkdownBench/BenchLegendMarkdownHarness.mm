#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <dlfcn.h>
#import <vector>
#import <algorithm>
#import <cmath>
#import <cstdio>
#import <cstring>

static CFTimeInterval gProcessLoadTime = 0;

static double currentPhysicalFootprintMiB(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = sizeof(info) / sizeof(natural_t);
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) {
        return 0.0;
    }
    return (double)info.phys_footprint / (1024.0 * 1024.0);
}

static int countViewsRecursive(NSView *v) {
    if (!v) return 0;
    int total = 1;
    for (NSView *sub in v.subviews) {
        total += countViewsRecursive(sub);
    }
    return total;
}

static void findScrollViews(NSView *v, NSMutableArray<NSScrollView *> *out) {
    if (!v) return;
    if ([v isKindOfClass:[NSScrollView class]]) {
        [out addObject:(NSScrollView *)v];
    }
    for (NSView *sub in v.subviews) {
        findScrollViews(sub, out);
    }
}

static NSScrollView *findMainDocumentScrollView(NSWindow *win) {
    if (!win || !win.contentView) return nil;
    NSMutableArray<NSScrollView *> *list = [NSMutableArray array];
    findScrollViews(win.contentView, list);
    NSScrollView *best = nil;
    CGFloat bestScore = 0;
    for (NSScrollView *sv in list) {
        if (sv.isHidden) continue;
        CGFloat docH = sv.documentView ? sv.documentView.frame.size.height : 0;
        CGFloat visW = sv.bounds.size.width;
        CGFloat visH = sv.bounds.size.height;
        if (visW < 300 || visH < 200) continue;
        CGFloat score = docH;
        if (score > bestScore) {
            bestScore = score;
            best = sv;
        }
    }
    return best;
}

static int countVisibleSubviewsInRect(NSView *v, NSRect clipInDoc, NSView *docView) {
    if (!v || v.isHidden || v.alphaValue <= 0.01) return 0;
    int count = 0;
    for (NSView *sub in v.subviews) {
        if (sub.isHidden || sub.alphaValue <= 0.01) continue;
        NSRect r = [sub convertRect:sub.bounds toView:docView];
        if (!NSIntersectsRect(r, clipInDoc)) continue;
        // Count leaf-like content views (e.g. text/enriched-markdown/block views)
        NSString *cls = NSStringFromClass([sub class]);
        if ([cls containsString:@"Text"] || [cls containsString:@"Markdown"] || [cls containsString:@"Paragraph"] || [cls containsString:@"Code"]) {
            if (r.size.height > 4 && r.size.width > 20) count++;
        }
        count += countVisibleSubviewsInRect(sub, clipInDoc, docView);
    }
    return count;
}

struct FrameStatsCpp {
    int frames = 0;
    double durationSec = 0;
    double fps = 0;
    double p50Ms = 0, p95Ms = 0, p99Ms = 0, maxMs = 0;
    double workP50Ms = 0, workP95Ms = 0, workMaxMs = 0;
    int droppedFrames = 0;
};

static double percentile(std::vector<double> v, double p) {
    if (v.empty()) return 0;
    std::sort(v.begin(), v.end());
    size_t idx = (size_t)std::llround((double)(v.size() - 1) * p);
    if (idx >= v.size()) idx = v.size() - 1;
    return v[idx];
}

static FrameStatsCpp computeStats(const std::vector<double> &intervals, const std::vector<double> &work, double durSec, double vsyncMs) {
    FrameStatsCpp s;
    if (intervals.empty()) return s;
    s.frames = (int)intervals.size() + 1;
    s.durationSec = durSec;
    s.fps = (double)s.frames / std::max(0.001, durSec);
    s.p50Ms = percentile(intervals, 0.50);
    s.p95Ms = percentile(intervals, 0.95);
    s.p99Ms = percentile(intervals, 0.99);
    s.maxMs = percentile(intervals, 1.0);
    s.workP50Ms = percentile(work, 0.50);
    s.workP95Ms = percentile(work, 0.95);
    s.workMaxMs = percentile(work, 1.0);
    double dropThresh = std::max(12.5, vsyncMs * 1.35);
    for (double dt : intervals) {
        if (dt > dropThresh) s.droppedFrames++;
    }
    return s;
}

@interface LegendBenchDriver : NSObject
@property (nonatomic, strong) NSTimer *waitTimer;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, weak) NSWindow *targetWindow;
@property (nonatomic, weak) NSScrollView *scrollView;
@end

@implementation LegendBenchDriver {
    NSString *_outPath;
    NSString *_fixturePath;
    BOOL _probeOnly;
    int _phase; // 0 = wait, 1 = scrub, 2 = resize, 3 = settle
    CFTimeInterval _phaseStart;
    CFTimeInterval _lastTick;
    int _tickIndex;
    double _vsyncMs;
    double _coldOpenMs;
    double _scrubDur;
    double _resizeDur;
    double _peakMiB;
    int _blankFrames;
    int _nsViewCount;
    double _docHeightInitial;
    BOOL _hasStageFrame;
    NSRect _stageFrame;
    CGFloat _resizeMinW;
    CGFloat _resizeMaxW;
    BOOL _skipActivate;
    std::vector<double> _scrubIntervals;
    std::vector<double> _scrubWork;
    std::vector<double> _resizeIntervals;
    std::vector<double> _resizeWork;
}

- (instancetype)initWithOutPath:(NSString *)outPath fixturePath:(NSString *)fixturePath probeOnly:(BOOL)probeOnly {
    self = [super init];
    if (self) {
        _outPath = [outPath copy];
        _fixturePath = [fixturePath copy];
        _probeOnly = probeOnly;
        _phase = 0;
        _vsyncMs = 16.667;
        _peakMiB = 0;
        _hasStageFrame = NO;
        _stageFrame = NSMakeRect(0, 0, 1120.0, 760.0);
        _resizeMinW = 820.0;
        _resizeMaxW = 1440.0;
        _skipActivate = NO;
        const char *frameEnv = getenv("BENCH_WINDOW_FRAME");
        if (frameEnv) {
            double x = 0, y = 0, w = 0, h = 0;
            if (sscanf(frameEnv, "%lf,%lf,%lf,%lf", &x, &y, &w, &h) == 4 && w >= 320.0 && h >= 240.0) {
                _hasStageFrame = YES;
                _stageFrame = NSMakeRect(x, y, w, h);
                if (w < 820.0) {
                    _resizeMinW = std::max((CGFloat)360.0, std::floor(w * 0.68));
                    _resizeMaxW = w;
                }
            }
        }
        const char *rangeEnv = getenv("BENCH_RESIZE_RANGE");
        if (rangeEnv) {
            double rMin = 0, rMax = 0;
            if (sscanf(rangeEnv, "%lf,%lf", &rMin, &rMax) == 2 && rMin >= 320.0 && rMax > rMin) {
                _resizeMinW = (CGFloat)rMin;
                _resizeMaxW = (CGFloat)rMax;
            }
        }
        const char *skipEnv = getenv("BENCH_SKIP_ACTIVATE");
        if (skipEnv && strcmp(skipEnv, "1") == 0) {
            _skipActivate = YES;
        }
    }
    return self;
}

- (void)startWatching {
    self.waitTimer = [NSTimer scheduledTimerWithTimeInterval:0.002 target:self selector:@selector(checkReady:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.waitTimer forMode:NSRunLoopCommonModes];
}

- (void)dumpViewTree:(NSView *)v depth:(int)depth maxDepth:(int)maxDepth {
    if (!v || depth > maxDepth) return;
    fprintf(stderr, "%*s%s frame=(%.0f,%.0f,%.0f,%.0f) subviews=%lu\n",
            depth * 2, "", NSStringFromClass([v class]).UTF8String,
            v.frame.origin.x, v.frame.origin.y, v.frame.size.width, v.frame.size.height,
            (unsigned long)v.subviews.count);
    for (NSView *sub in v.subviews) {
        [self dumpViewTree:sub depth:depth + 1 maxDepth:maxDepth];
    }
}

- (void)checkReady:(NSTimer *)timer {
    CFTimeInterval elapsedWait = CACurrentMediaTime() - gProcessLoadTime;
    NSWindow *bestWin = nil;
    NSScrollView *bestSV = nil;
    for (NSWindow *w in NSApp.windows) {
        if (!w.isVisible || w.frame.size.width < 300 || w.frame.size.height < 300) continue;
        NSScrollView *sv = findMainDocumentScrollView(w);
        if (sv && sv.documentView && sv.documentView.frame.size.height > 2000) {
            int visContent = countVisibleSubviewsInRect(sv.documentView, sv.documentVisibleRect, sv.documentView);
            if (visContent >= 1) {
                bestWin = w;
                bestSV = sv;
                break;
            }
        }
    }

    if (!bestWin || !bestSV) {
        if (elapsedWait > 35.0) {
            fprintf(stderr, "[LegendBench] TIMEOUT waiting for document render after %.1fs (windows=%lu)\n",
                    elapsedWait, (unsigned long)NSApp.windows.count);
            for (NSWindow *w in NSApp.windows) {
                fprintf(stderr, "[LegendBench] win title='%s' vis=%d frame=(%.0f,%.0f,%.0f,%.0f)\n",
                        w.title.UTF8String, w.isVisible, w.frame.origin.x, w.frame.origin.y, w.frame.size.width, w.frame.size.height);
                if (w.isVisible) {
                    NSScrollView *sv = findMainDocumentScrollView(w);
                    fprintf(stderr, "  bestSV=%s docH=%.1f\n",
                            sv ? NSStringFromClass([sv class]).UTF8String : "nil",
                            sv && sv.documentView ? sv.documentView.frame.size.height : 0.0);
                }
            }
            [self.waitTimer invalidate];
            exit(1);
        }
        return;
    }

    [self.waitTimer invalidate];
    self.waitTimer = nil;
    self.targetWindow = bestWin;
    self.scrollView = bestSV;
    _coldOpenMs = (CACurrentMediaTime() - gProcessLoadTime) * 1000.0;
    _docHeightInitial = bestSV.documentView.frame.size.height;
    _peakMiB = std::max(_peakMiB, currentPhysicalFootprintMiB());

    fprintf(stderr, "[LegendBench] READY in %.1f ms! docH=%.0f svClass=%s flipped=%d winFrame=(%.0f,%.0f) views=%d ram=%.1f MiB\n",
            _coldOpenMs, _docHeightInitial, NSStringFromClass([bestSV class]).UTF8String,
            bestSV.documentView.isFlipped ? 1 : 0,
            bestWin.frame.size.width, bestWin.frame.size.height,
            countViewsRecursive(bestWin.contentView), _peakMiB);

    if (_probeOnly) {
        [self dumpViewTree:bestSV depth:0 maxDepth:5];
        exit(0);
    }

    // Hide any secondary restored/welcome windows so strictly ONE LegendMarkdown window is ever on screen
    for (NSWindow *w in NSApp.windows) {
        if (w != bestWin && w.isVisible) {
            [w orderOut:nil];
        }
    }

    // Standardize window to requested stage frame (or exact 1120x760 default)
    NSRect f = bestWin.frame;
    if (_hasStageFrame) {
        [bestWin setFrame:_stageFrame display:YES animate:NO];
    } else {
        [bestWin setFrame:NSMakeRect(f.origin.x, f.origin.y, 1120.0, 760.0) display:YES animate:NO];
    }
    [bestWin orderFrontRegardless];
    if (!_skipActivate) {
        [bestWin makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
    }
    [bestWin layoutIfNeeded];
    [bestWin displayIfNeeded];

    // Give React/LegendList 250ms to settle at 1120x760 before starting timed scrub
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(250 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        [self startScrubPhase];
    });
}

- (void)startScrubPhase {
    NSWindow *win = self.targetWindow;
    NSScrollView *sv = self.scrollView;
    if (!win || !sv) exit(1);

    _phase = 1;
    _phaseStart = CACurrentMediaTime();
    _lastTick = _phaseStart;
    _tickIndex = 0;
    if (win.screen.maximumFramesPerSecond > 0) {
        _vsyncMs = 1000.0 / (double)win.screen.maximumFramesPerSecond;
    }

    CADisplayLink *dl = [sv displayLinkWithTarget:self selector:@selector(onVSync:)];
    dl.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    [dl addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.displayLink = dl;
}

- (void)onVSync:(CADisplayLink *)link {
    static const float kTeleports[16] = {
        0.0f, 0.99f, 0.12f, 0.87f, 0.50f, 0.995f, 0.03f, 0.94f,
        0.25f, 0.78f, 0.36f, 0.64f, 0.01f, 0.97f, 0.44f, 0.56f
    };

    NSWindow *win = self.targetWindow;
    NSScrollView *sv = self.scrollView;
    if (!win || !sv || !sv.documentView) return;
    for (NSWindow *other in NSApp.windows) {
        if (other != win && other.isVisible) {
            [other orderOut:nil];
        }
    }

    CFTimeInterval now = CACurrentMediaTime();
    double dtMs = (now - _lastTick) * 1000.0;
    _lastTick = now;
    _tickIndex++;
    if (_tickIndex % 15 == 0) {
        _peakMiB = std::max(_peakMiB, currentPhysicalFootprintMiB());
    }

    if (_phase == 1) {
        double elapsed = now - _phaseStart;
        // Measure blank coverage of the *previous* scroll target after a full vsync window has elapsed,
        // so async renderers (RN Fabric / LegendList) get the entire frame interval rather than 0 ms!
        if (_tickIndex > 1) {
            int visContent = countVisibleSubviewsInRect(sv.documentView, sv.documentVisibleRect, sv.documentView);
            if (visContent == 0) _blankFrames++;
        }
        if (elapsed >= 3.0) {
            _scrubDur = elapsed;
            _phase = 2;
            _phaseStart = now;
            _lastTick = now;
            _tickIndex = 0;
            return;
        }
        if (_tickIndex > 1) _scrubIntervals.push_back(dtMs);
        int slot = std::max(0, (int)((elapsed - 1.5) / 0.033333));
        float frac = (elapsed < 1.5) ? (float)(0.5 - 0.5 * std::cos(elapsed * 4.2)) : kTeleports[slot % 16];
        CFTimeInterval w0 = CACurrentMediaTime();
        CGFloat docH = sv.documentView.frame.size.height;
        CGFloat visH = sv.contentView.bounds.size.height;
        CGFloat maxY = std::max((CGFloat)0.0, docH - visH);
        CGFloat targetY = (CGFloat)frac * maxY;
        if (!sv.documentView.isFlipped) {
            targetY = maxY - targetY;
        }
        [sv.contentView scrollToPoint:NSMakePoint(0, targetY)];
        [sv reflectScrolledClipView:sv.contentView];
        [win layoutIfNeeded];
        [win displayIfNeeded];
        double workMs = (CACurrentMediaTime() - w0) * 1000.0;
        _scrubWork.push_back(workMs);
    } else if (_phase == 2) {
        double elapsed = now - _phaseStart;
        if (elapsed >= 3.0) {
            _resizeDur = elapsed;
            NSRect f = win.frame;
            if (_hasStageFrame) {
                [win setFrame:_stageFrame display:YES animate:NO];
            } else {
                [win setFrame:NSMakeRect(f.origin.x, f.origin.y, 1120.0, 760.0) display:YES animate:NO];
            }
            [win layoutIfNeeded];
            [win displayIfNeeded];
            _nsViewCount = countViewsRecursive(win.contentView);
            _peakMiB = std::max(_peakMiB, currentPhysicalFootprintMiB());
            [link invalidate];
            self.displayLink = nil;
            _phase = 3;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2000 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                [self finishAndWriteReport];
            });
            return;
        }
        if (_tickIndex > 1) _resizeIntervals.push_back(dtMs);
        double wave = 0.5 - 0.5 * std::cos(elapsed * 3.4);
        CGFloat targetW = std::round(_resizeMinW + wave * (_resizeMaxW - _resizeMinW));
        NSRect f = win.frame;
        CGFloat targetX = _hasStageFrame ? _stageFrame.origin.x : f.origin.x;
        CGFloat targetY = _hasStageFrame ? _stageFrame.origin.y : f.origin.y;
        CGFloat targetH = _hasStageFrame ? _stageFrame.size.height : 760.0;
        CFTimeInterval w0 = CACurrentMediaTime();
        [win setFrame:NSMakeRect(targetX, targetY, targetW, targetH) display:YES animate:NO];
        [win layoutIfNeeded];
        [win displayIfNeeded];
        double workMs = (CACurrentMediaTime() - w0) * 1000.0;
        _resizeWork.push_back(workMs);
    }
}

- (void)finishAndWriteReport {
    double settledMiB = currentPhysicalFootprintMiB();
    _peakMiB = std::max(_peakMiB, settledMiB);
    FrameStatsCpp sc = computeStats(_scrubIntervals, _scrubWork, _scrubDur, _vsyncMs);
    FrameStatsCpp rz = computeStats(_resizeIntervals, _resizeWork, _resizeDur, _vsyncMs);

    unsigned long long fileBytes = 0;
    if (_fixturePath.length > 0) {
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:_fixturePath error:nil];
        fileBytes = [attrs[NSFileSize] unsignedLongLongValue];
    }

    NSString *escapedFixturePath = [[(_fixturePath ?: @"")
        stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
        stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    NSString *json = [NSString stringWithFormat:
        @"{\n"
        @"  \"blankFrames\": %d,\n"
        @"  \"blockCount\": 0,\n"
        @"  \"coldOpenToFirstFrameMs\": %.3f,\n"
        @"  \"docHeightInitial\": %.1f,\n"
        @"  \"fixtureBytes\": %llu,\n"
        @"  \"fixturePath\": \"%@\",\n"
        @"  \"framework\": \"legendlist-rn\",\n"
        @"  \"indexMs\": 0,\n"
        @"  \"nsViewCount\": %d,\n"
        @"  \"peakFootprintMiB\": %.3f,\n"
        @"  \"resizePhase\": {\n"
        @"    \"droppedFrames\": %d,\n"
        @"    \"durationSec\": %.4f,\n"
        @"    \"fps\": %.3f,\n"
        @"    \"frames\": %d,\n"
        @"    \"maxMs\": %.3f,\n"
        @"    \"p50Ms\": %.3f,\n"
        @"    \"p95Ms\": %.3f,\n"
        @"    \"p99Ms\": %.3f,\n"
        @"    \"workMaxMs\": %.3f,\n"
        @"    \"workP50Ms\": %.3f,\n"
        @"    \"workP95Ms\": %.3f\n"
        @"  },\n"
        @"  \"scrubPhase\": {\n"
        @"    \"droppedFrames\": %d,\n"
        @"    \"durationSec\": %.4f,\n"
        @"    \"fps\": %.3f,\n"
        @"    \"frames\": %d,\n"
        @"    \"maxMs\": %.3f,\n"
        @"    \"p50Ms\": %.3f,\n"
        @"    \"p95Ms\": %.3f,\n"
        @"    \"p99Ms\": %.3f,\n"
        @"    \"workMaxMs\": %.3f,\n"
        @"    \"workP50Ms\": %.3f,\n"
        @"    \"workP95Ms\": %.3f\n"
        @"  },\n"
        @"  \"searchMatches\": 0,\n"
        @"  \"searchMs\": -1,\n"
        @"  \"settledFootprintMiB\": %.3f\n"
        @"}\n",
        _blankFrames,
        _coldOpenMs,
        _docHeightInitial,
        fileBytes,
        escapedFixturePath,
        _nsViewCount,
        _peakMiB,
        rz.droppedFrames, rz.durationSec, rz.fps, rz.frames, rz.maxMs, rz.p50Ms, rz.p95Ms, rz.p99Ms, rz.workMaxMs, rz.workP50Ms, rz.workP95Ms,
        sc.droppedFrames, sc.durationSec, sc.fps, sc.frames, sc.maxMs, sc.p50Ms, sc.p95Ms, sc.p99Ms, sc.workMaxMs, sc.workP50Ms, sc.workP95Ms,
        settledMiB
    ];

    if (_outPath.length > 0) {
        [json writeToFile:_outPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    fprintf(stderr, "[LegendBench] DONE:\n%s\n", json.UTF8String);
    exit(0);
}

@end

static LegendBenchDriver *gDriver = nil;

__attribute__((constructor))
static void legendBenchInit(void) {
    gProcessLoadTime = CACurrentMediaTime();
    const char *outEnv = getenv("ZEROKIT_LEGEND_BENCH_OUT");
    const char *probeEnv = getenv("ZEROKIT_LEGEND_BENCH_PROBE");
    if (!outEnv && !probeEnv) return;
    const char *fixtureEnv = getenv("ZEROKIT_LEGEND_BENCH_FILE");
    NSString *outPath = outEnv ? [NSString stringWithUTF8String:outEnv] : @"";
    NSString *fixturePath = fixtureEnv ? [NSString stringWithUTF8String:fixtureEnv] : @"";
    BOOL probeOnly = (probeEnv != nullptr && strcmp(probeEnv, "1") == 0);

    dispatch_async(dispatch_get_main_queue(), ^{
        gDriver = [[LegendBenchDriver alloc] initWithOutPath:outPath fixturePath:fixturePath probeOnly:probeOnly];
        [gDriver startWatching];
    });
}
