;;; FEX: run x86 and x86-64 Linux programs on the Pro¹x (AArch64).
;;;
;;; The author's private channel (mlaparie packages fex) has the same
;;; package; keep the two in sync.  (fxtec-pro1x services fex) registers it
;;; as the binfmt_misc handler, so x86 programs run as if native.  Each user
;;; then needs an x86 root file system for the libraries (FEXRootFSFetcher).
;;; State (2026-11-29, Pro¹x): built on the phone, runs x86-64 Electron and
;;; Chromium programs through binfmt_misc.

(define-module (fxtec-pro1x packages fex)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages cpp)
  #:use-module (gnu packages curl)
  #:use-module (gnu packages digest)
  #:use-module (gnu packages file-systems)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages llvm)
  #:use-module (gnu packages pkg-config)
  #:use-module (gnu packages pretty-print)
  #:use-module (gnu packages python)
  #:use-module (gnu packages qt)
  #:use-module (guix build-system cmake)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module (guix packages)
  #:use-module ((guix licenses) #:prefix license:))

;; Submodules FEX needs that are forks or not packaged in Guix.  The other
;; submodules are either replaced by Guix packages or only used by tests.
(define (fex-submodule url commit hash)
  (origin
    (method git-fetch)
    (uri (git-reference
          (url url)
          (commit commit)))
    (file-name (git-file-name (basename url ".git") (string-take commit 7)))
    (sha256 (base32 hash))))

(define fex-jemalloc
  (fex-submodule "https://github.com/FEX-Emu/jemalloc.git"
                 "8436195ad5e1bc347d9b39743af3d29abee59f06"
                 "0q9afqh9yf9ld0bf1mvjbdnli43m08fyqgfv1wd8vynha6s7n64n"))

(define fex-rpmalloc
  (fex-submodule "https://github.com/FEX-Emu/rpmalloc.git"
                 "ed227446afce6ff505b312bae1e10a3daaeeea39"
                 "032s4dlvlp2m7kvn9d7w48g0rdpzp20yfvisifsk3j3gkazhcbz1"))

(define fex-drm-headers
  (fex-submodule "https://github.com/FEX-Emu/drm-headers.git"
                 "3e49836995c1dcb3df709440ad2f270b569c6a5f"
                 "0jscj6b5dmrfhjvf1kh30lzndn3yhganr3468x9wp60q1dg7ri3d"))

(define fex-cpp-optparse
  (fex-submodule "https://github.com/Sonicadvance1/cpp-optparse"
                 "9f94388a339fcbb0bc95c17768eb786c85988f6e"
                 "12r7djpa3ksl2gpgcrsdj6dk1k5fpd54b403wwiq97b8z1bjqmz0"))

(define-public fex-emu
  (package
    (name "fex-emu")
    (version "2611.1")
    (source (origin
              (method git-fetch)
              (uri (git-reference
                    (url "https://github.com/FEX-Emu/FEX")
                    (commit (string-append "FEX-" version))))
              (file-name (git-file-name name version))
              (sha256
               (base32 "1bjpmlq7dwh3v52x185dk24dyn7qhf4x275pl9pfnmwrp0mhghzi"))))
    (build-system cmake-build-system)
    (arguments
     (list
      ;; The tests need x86 guest binaries and an x86 rootfs.
      #:tests? #f
      #:configure-flags
      #~(list "-DCMAKE_BUILD_TYPE=Release"
              "-DCMAKE_C_COMPILER=clang"
              "-DCMAKE_CXX_COMPILER=clang++"
              "-DCMAKE_AR=llvm-ar"
              "-DCMAKE_RANLIB=llvm-ranlib"
              "-DUSE_LINKER=lld"
              "-DBUILD_TESTING=OFF"
              "-DENABLE_CCACHE=OFF"
              ;; Default is tuning for the build machine's CPU.
              "-DTUNE_CPU=none"
              (string-append "-DOVERRIDE_VERSION=FEX-" #$version)
              "-DOVERRIDE_HASH=4f9c1f1e36443d22d7655477e34f51b95b685bf1")
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'unpack 'unpack-submodules
            (lambda _
              (for-each
               (lambda (source target)
                 (copy-recursively source target))
               (list #$fex-jemalloc #$fex-rpmalloc
                     #$fex-drm-headers #$fex-cpp-optparse)
               '("External/jemalloc_glibc" "External/rpmalloc"
                 "External/drm-headers" "Source/Common/cpp-optparse"))))
          (add-after 'install 'wrap-rootfs-tools
            ;; FEXServer mounts the x86 rootfs image and FEXRootFSFetcher
            ;; downloads and extracts it; both look these tools up on PATH.
            ;; Append, so the setuid fusermount3 of the system comes first.
            (lambda* (#:key inputs #:allow-other-keys)
              (let ((path (map (lambda (tool)
                                 (dirname (search-input-file inputs tool)))
                               '("bin/curl" "bin/squashfuse"
                                 "bin/unsquashfs"))))
                (for-each
                 (lambda (program)
                   (wrap-program (string-append #$output "/bin/" program)
                     `("PATH" suffix ,path)))
                 '("FEXServer" "FEXRootFSFetcher"))))))))
    (native-inputs
     (list clang-toolchain-22
           (make-lld-wrapper lld-22)
           llvm-22
           pkg-config
           python))
    (inputs
     (list bash-minimal
           curl
           fmt
           qtbase
           qtdeclarative
           range-v3
           squashfs-tools
           squashfuse
           unordered-dense
           xxhash))
    (supported-systems '("aarch64-linux"))
    (home-page "https://fex-emu.com/")
    (synopsis "Run x86 and x86-64 Linux programs on AArch64")
    (description
     "FEX is a fast user-space emulator that runs x86 and x86-64 Linux
binaries on AArch64 hosts.  It translates x86 code with a JIT, forwards
system calls to the host kernel, and can run 32-bit and 64-bit programs,
including games.  It needs an x86 root file system image, which
@command{FEXRootFSFetcher} can download, and @command{FEXConfig} offers a
graphical configuration tool.")
    ;; FEX itself is MIT; bundled jemalloc is BSD-2, rpmalloc is public
    ;; domain or MIT, SoftFloat is BSD-3.
    (license (list license:expat license:bsd-2 license:bsd-3
                   license:public-domain))))
