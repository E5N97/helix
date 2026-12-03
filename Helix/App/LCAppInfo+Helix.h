//
//  LCAppInfo+Helix.h
//  Helix
//
//  Helix's additions to LiveContainer's LCAppInfo, as a category so LCAppInfo.h/.m stay close
//  to upstream.
//

#import "../../LiveContainerSwiftUI/Models/LCAppInfo.h"

NS_ASSUME_NONNULL_BEGIN

@interface LCAppInfo (Helix)
/// A Helix per-app option stored with the app's LiveContainer settings.
- (nullable id)helixOptionForKey:(NSString *)key;
- (void)setHelixOption:(nullable id)value forKey:(NSString *)key;
/// The main executable and every framework and dylib it ships are signed.
- (BOOL)helixSignaturesValid;
@end

NS_ASSUME_NONNULL_END
