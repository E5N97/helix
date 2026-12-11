# download openssl
curl -LO https://github.com/krzyzanowskim/OpenSSL/releases/download/3.6.5000/OpenSSL.xcframework.zip
unzip OpenSSL.xcframework.zip
rm OpenSSL.xcframework.zip
mv OpenSSL.xcframework Dependencies/OpenSSL.xcframework
# download idevice (on-device JIT), pinned to the build StikDebug ships
IDEVICE_REF=63713ea2100660dc7066ee0e8d962858026f97aa
mkdir -p Dependencies/idevice
for f in idevice.h libidevice_ffi.a module.modulemap; do
  curl -fL -o "Dependencies/idevice/$f" "https://raw.githubusercontent.com/StikDebug/StikDebug/$IDEVICE_REF/StikDebug/idevice/$f"
done
# build em_proxy (WireGuard loopback for built-in JIT)
bash .github/build_em_proxy.sh
