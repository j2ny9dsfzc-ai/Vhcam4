#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>

static NSURL *gSelectedVideoURL = nil;
static BOOL gVCamEnabled = NO;
static AVAssetReader *gAssetReader = nil;
static AVAssetReaderTrackOutput *gVideoOutput = nil;
static UIButton *gFloatingButton = nil;

@interface VCamHelper : NSObject <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
+ (instancetype)sharedInstance;
- (void)showMenu;
- (void)resetReader;
- (CMSampleBufferRef)nextSampleBufferWithTimingFrom:(CMSampleBufferRef)origBuffer;
@end

@implementation VCamHelper

+ (instancetype)sharedInstance {
    static VCamHelper *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[VCamHelper alloc] init];
        NSString *savedPath = [[NSUserDefaults standardUserDefaults] stringForKey:@"VCamSavedVideoPath"];
        if (savedPath && [[NSFileManager defaultManager] fileExistsAtPath:savedPath]) {
            gSelectedVideoURL = [NSURL fileURLWithPath:savedPath];
        }
    });
    return instance;
}

- (void)resetReader {
    if (gAssetReader) {
        [gAssetReader cancelReading];
        gAssetReader = nil;
        gVideoOutput = nil;
    }
    if (!gSelectedVideoURL) return;

    AVAsset *asset = [AVAsset assetWithURL:gSelectedVideoURL];
    AVAssetTrack *videoTrack = [[asset tracksWithMediaType:AVMediaTypeVideo] firstObject];
    if (!videoTrack) return;

    NSError *error = nil;
    gAssetReader = [[AVAssetReader alloc] initWithAsset:asset error:&error];
    if (error || !gAssetReader) return;

    NSDictionary *outputSettings = @{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
    };
    gVideoOutput = [[AVAssetReaderTrackOutput alloc] initWithTrack:videoTrack outputSettings:outputSettings];
    gVideoOutput.alwaysCopiesSampleData = NO;

    if ([gAssetReader canAddOutput:gVideoOutput]) {
        [gAssetReader addOutput:gVideoOutput];
        [gAssetReader startReading];
    }
}

- (CMSampleBufferRef)nextSampleBufferWithTimingFrom:(CMSampleBufferRef)origBuffer {
    if (!gVCamEnabled || !gSelectedVideoURL) return NULL;

    if (!gAssetReader || gAssetReader.status != AVAssetReaderStatusReading) {
        [self resetReader];
    }

    CMSampleBufferRef videoSample = [gVideoOutput copyNextSampleBuffer];
    if (!videoSample) {
        [self resetReader];
        videoSample = [gVideoOutput copyNextSampleBuffer];
    }
    if (!videoSample) return NULL;

    CVImageBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(videoSample);
    if (!pixelBuffer) {
        CFRelease(videoSample);
        return NULL;
    }

    CMSampleTimingInfo timingInfo = kCMTimingInfoInvalid;
    CMSampleBufferGetSampleTimingInfo(origBuffer, 0, &timingInfo);

    CMVideoFormatDescriptionRef formatDesc = NULL;
    CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, pixelBuffer, &formatDesc);

    CMSampleBufferRef newBuffer = NULL;
    if (formatDesc) {
        CMSampleBufferCreateReadyWithImageBuffer(
            kCFAllocatorDefault,
            pixelBuffer,
            formatDesc,
            &timingInfo,
            &newBuffer
        );
        CFRelease(formatDesc);
    }

    CFRelease(videoSample);
    return newBuffer;
}

- (UIViewController *)topViewController {
    UIWindow *window = nil;
    for (UIWindowScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (scene.activationState == UISceneActivationStateForegroundActive) {
            for (UIWindow *w in scene.windows) {
                if (w.isKeyWindow) { window = w; break; }
            }
        }
    }
    UIViewController *top = window.rootViewController;
    while (top.presentedViewController) {
        top = top.presentedViewController;
    }
    return top;
}

- (void)showMenu {
    UIViewController *topVC = [self topViewController];
    if (!topVC) return;

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"VCam iOS 17"
                                                                   message:gSelectedVideoURL ? gSelectedVideoURL.lastPathComponent : @"Chưa chọn video"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    NSString *toggleTitle = gVCamEnabled ? @"Tắt Camera Ảo (Đang BẬT)" : @"Bật Camera Ảo (Đang TẮT)";
    [alert addAction:[UIAlertAction actionWithTitle:toggleTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        gVCamEnabled = !gVCamEnabled;
        if (gVCamEnabled) [[VCamHelper sharedInstance] resetReader];
        gFloatingButton.backgroundColor = gVCamEnabled ? [UIColor systemGreenColor] : [[UIColor blackColor] colorWithAlphaComponent:0.6];
    }]];

    [alert addAction:[UIAlertAction actionWithTitle:@"Chọn Video từ Thư viện Ảnh" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        UIImagePickerController *picker = [[UIImagePickerController alloc] init];
        picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
        picker.mediaTypes = @[@"public.movie"];
        picker.delegate = self;
        [topVC presentViewController:picker animated:YES completion:nil];
    }]];

    [alert addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [topVC presentViewController:alert animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey,id> *)info {
    NSURL *pickedURL = info[UIImagePickerControllerMediaURL];
    if (pickedURL) {
        NSString *docDir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        NSString *destPath = [docDir stringByAppendingPathComponent:@"vcam_active.mp4"];
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm removeItemAtPath:destPath error:nil];
        [fm copyItemAtURL:pickedURL toURL:[NSURL fileURLWithPath:destPath] error:nil];

        gSelectedVideoURL = [NSURL fileURLWithPath:destPath];
        [[NSUserDefaults standardUserDefaults] setObject:destPath forKey:@"VCamSavedVideoPath"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [self resetReader];
    }
    [picker dismissViewControllerAnimated:YES completion:nil];
}

@end

// Hook Delegate nhận khung hình Camera
static void (*orig_didOutputSampleBuffer)(id, SEL, AVCaptureOutput *, CMSampleBufferRef, AVCaptureConnection *);

static void hooked_didOutputSampleBuffer(id self, SEL _cmd, AVCaptureOutput *output, CMSampleBufferRef sampleBuffer, AVCaptureConnection *connection) {
    if (gVCamEnabled && [output isKindOfClass:[AVCaptureVideoDataOutput class]]) {
        CMSampleBufferRef customBuffer = [[VCamHelper sharedInstance] nextSampleBufferWithTimingFrom:sampleBuffer];
        if (customBuffer) {
            orig_didOutputSampleBuffer(self, _cmd, output, customBuffer, connection);
            CFRelease(customBuffer);
            return;
        }
    }
    orig_didOutputSampleBuffer(self, _cmd, output, sampleBuffer, connection);
}

%hook AVCaptureVideoDataOutput

- (void)setSampleBufferDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate>)sampleBufferDelegate queue:(dispatch_queue_t)sampleBufferCallbackQueue {
    if (sampleBufferDelegate) {
        Class cls = [sampleBufferDelegate class];
        SEL targetSEL = @selector(captureOutput:didOutputSampleBuffer:fromConnection:);
        Method m = class_getInstanceMethod(cls, targetSEL);
        if (m && method_getImplementation(m) != (IMP)hooked_didOutputSampleBuffer) {
            orig_didOutputSampleBuffer = (void *)method_getImplementation(m);
            method_setImplementation(m, (IMP)hooked_didOutputSampleBuffer);
        }
    }
    %orig;
}

%end

// Khởi tạo nút nổi trên màn hình ứng dụng
%hook UIWindow

- (void)makeKeyAndVisible {
    %orig;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [VCamHelper sharedInstance];
            gFloatingButton = [UIButton buttonWithType:UIButtonTypeSystem];
            gFloatingButton.frame = CGRectMake(20, 120, 44, 44);
            gFloatingButton.layer.cornerRadius = 22;
            gFloatingButton.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.6];
            [gFloatingButton setTitle:@"🎥" forState:UIControlStateNormal];
            [gFloatingButton addTarget:[VCamHelper sharedInstance] action:@selector(showMenu) forControlEvents:UIControlEventTouchUpInside];

            UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(vcam_handlePan:)];
            [gFloatingButton addGestureRecognizer:pan];
            [self addSubview:gFloatingButton];
        });
    });
}

%new
- (void)vcam_handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint translation = [pan translationInView:self];
    gFloatingButton.center = CGPointMake(gFloatingButton.center.x + translation.x, gFloatingButton.center.y + translation.y);
    [pan setTranslation:CGPointZero inView:self];
}

%end
