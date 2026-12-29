#import <Foundation/Foundation.h>

#import "../Rendering/VideoSurface.h"

NS_ASSUME_NONNULL_BEGIN
typedef void(NS_SWIFT_UI_ACTOR ^ LUReply)(NSString* message);
typedef void(NS_SWIFT_UI_ACTOR ^ LUDataReply)(NSData* _Nullable result);
@interface LUCore : NSObject
@property (readonly) BOOL ownsLock;
@property (readonly) BOOL signedIn;
@property (readonly) NSString* account;
@property (readonly) NSString* pending;
@property (readonly) NSString* controller;
@property (readonly) BOOL controllerConnected;
@property (readonly) NSArray<NSString*>* favorites;
@property (readonly) NSArray<NSString*>* recent;
@property (readonly) NSDictionary<NSString*, NSNumber*>* settings;
@property (readonly) NSDictionary<NSString*, NSString*>* status;
- (BOOL)change:(NSString*)key value:(NSInteger)value;
- (NSString*)preview;
- (NSData*)catalog;
- (NSString*)coverPath:(NSString*)game;
- (void)previewImageURL:(NSString*)game reply:(LUReply)reply;
- (NSArray<NSString*>*)search:(NSString*)query;
- (void)loadProfile:(LUDataReply)reply;
- (void)playHistory:(NSString*)game reply:(LUDataReply)reply;
- (void)syncLibrary:(LUReply)reply;
- (BOOL)favorite:(NSString*)game;
- (void)login:(void(NS_SWIFT_UI_ACTOR ^)(NSData* _Nullable code, NSString* message, BOOL done))reply;
- (void)cancelLogin;
- (BOOL)begin:(NSString*)game;
- (void)finish:(LUReply)reply;
- (void)retryRelease:(LUReply)reply;
- (void)render:(LUVideoSurface*)view;
- (void)suspend:(BOOL)hidden;
- (void)releaseControls;
- (void)releaseDesktopInput;
- (void)moveByX:(int16_t)dx y:(int16_t)dy NS_SWIFT_NAME(move(byX:y:));
- (void)relativeButton:(int)button down:(BOOL)pressed;
- (void)scrollSteps:(int)steps;
@property (readonly) BOOL padActive;
- (NSInteger)poll:(BOOL)playing;
- (void)pulse;
- (void)key:(int)vk down:(BOOL)pressed flags:(int)mod;
- (void)pointer:(double)x y:(double)y button:(int)button down:(BOOL)pressed;
@end
NS_ASSUME_NONNULL_END
