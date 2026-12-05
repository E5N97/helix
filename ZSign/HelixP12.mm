//
//  HelixP12.mm
//  Helix
//
//  Reads the certificates out of a .p12 with OpenSSL, the same way ZSign does when it signs. SideStore writes its
//  .p12 with the old (legacy) encryption, which Apple's reader on iOS 27 refuses, so Helix can't compare it with
//  the certificate it's signed with through Security.framework. Helix-owned: a category, no upstream file changed.
//

#import <Foundation/Foundation.h>
#import "zsigner.h"
#include <openssl/err.h>
#include <openssl/pkcs12.h>
#include <openssl/provider.h>
#include <openssl/x509.h>

static NSData *HelixDER(X509 *cert) {
    if (!cert) return nil;
    unsigned char *der = NULL;
    int length = i2d_X509(cert, &der);
    if (length <= 0 || !der) return nil;
    NSData *data = [NSData dataWithBytes:der length:(NSUInteger)length];
    OPENSSL_free(der);
    return data;
}

@implementation ZSigner (Helix)

/// The certificates in a .p12 as DER, the signing certificate first. Nil if OpenSSL can't open it with the password.
+ (NSArray<NSData *> *)helixCertificatesInP12:(NSData *)p12Data pass:(NSString *)pass {
    if (p12Data.length == 0) return nil;
    // Loading one provider by hand stops OpenSSL loading the default one by itself, so load both.
    OSSL_PROVIDER_load(NULL, "default");
    OSSL_PROVIDER_load(NULL, "legacy");

    const unsigned char *bytes = (const unsigned char *)p12Data.bytes;
    PKCS12 *p12 = d2i_PKCS12(NULL, &bytes, (long)p12Data.length);
    if (!p12) { ERR_clear_error(); return nil; }

    EVP_PKEY *key = NULL;
    X509 *cert = NULL;
    STACK_OF(X509) *chain = NULL;
    const char *password = pass.UTF8String ?: "";
    int ok = PKCS12_parse(p12, password, &key, &cert, &chain);
    PKCS12_free(p12);

    NSMutableArray<NSData *> *found = [NSMutableArray array];
    if (ok) {
        NSData *der = HelixDER(cert);
        if (der) [found addObject:der];
        for (int i = 0; chain && i < sk_X509_num(chain); i++) {
            NSData *extra = HelixDER(sk_X509_value(chain, i));
            if (extra) [found addObject:extra];
        }
    }
    EVP_PKEY_free(key);
    X509_free(cert);
    sk_X509_pop_free(chain, X509_free);
    ERR_clear_error();
    return ok ? found : nil;
}

@end
