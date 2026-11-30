# syntax=docker/dockerfile:1.7
#
# Commit image for tachyon (kroma-network). Upstream builds with Bazel and fetches every
# dependency over the network; this image instead installs the C/C++ deps from pinned apt
# (gflags, gtest, rapidjson, gmp) and builds upstream's own pinned abseil (20230125.3) and patched
# glog (0.5.0, bazel/tachyon_deps.bzl) from source under /opt/toolchains/deps, because Debian's abseil is
# configured with absl::string_view != std::string_view and tachyon does not compile against it.
# mayhem/build.sh then compiles the tachyon sources the harnesses need directly with clang.
FROM ghcr.io/savantenvs/base:20261023

ARG COMMIT
ARG REPO_URL
ARG SOURCE_DATE_EPOCH
ARG SANITIZER_FLAGS
ARG COVERAGE_FLAGS=
ARG MAYHEM_JOBS=

USER root
RUN [ -n "$SOURCE_DATE_EPOCH" ] && repro-sources-list.sh || true ; \
    apt-get update && apt-get install -yq --no-install-recommends \
        cmake unzip patch libgflags-dev libgtest-dev rapidjson-dev libgmp-dev \
 && rm -rf /var/lib/apt/lists/*

# abseil-cpp 20230125.3, the version upstream pins (bazel/tachyon_deps.bzl), static, C++17,
# uninstrumented, -g -gdwarf-3 (SPEC 6.2 item 19).
ARG ABSL_VER=20230125.3
ARG ABSL_SHA256=51d676b6846440210da48899e4df618a357e6e44ecde7106f1e44ea16ae8adc7
RUN d=/opt/toolchains/deps/abseil-${ABSL_VER} && mkdir -p "$d/src" /tmp/dep-build \
 && curl -fsSL -o /tmp/dep.zip https://github.com/abseil/abseil-cpp/archive/${ABSL_VER}.zip \
 && echo "${ABSL_SHA256}  /tmp/dep.zip" | sha256sum -c - \
 && unzip -q /tmp/dep.zip -d /tmp/dep-unz && cp -a /tmp/dep-unz/abseil-cpp-${ABSL_VER}/. "$d/src/" \
 && cd /tmp/dep-build \
 && cmake "$d/src" -DCMAKE_INSTALL_PREFIX="$d" -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_CXX_STANDARD=17 -DABSL_PROPAGATE_CXX_STD=ON -DBUILD_SHARED_LIBS=OFF -DABSL_BUILD_TESTING=OFF \
      -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_CXX_FLAGS="-O2 -g -gdwarf-3" \
 && make -j"$(nproc)" install \
 && cd / && rm -rf /tmp/dep-build /tmp/dep.zip /tmp/dep-unz && chmod -R a+rX "$d"
ENV ABSL_PREFIX=/opt/toolchains/deps/abseil-20230125.3

# glog 0.5.0 with upstream's two patches (bazel/tachyon_deps.bzl, third_party/glog/*.patch), static,
# uninstrumented, -g -gdwarf-3. Debian's glog lacks enable_constexpr_check_op.patch, and tachyon's
# constexpr BigInt constants (the generated bn254::Fr config) DCHECK in a constant expression.
ARG GLOG_VER=0.5.0
ARG GLOG_SHA256=21bc744fb7f2fa701ee8db339ded7dce4f975d0d55837a97be7d46e8382dea5a
COPY third_party/glog/enable_constexpr_check_op.patch third_party/glog/enable_elaborate_ostream_operator.patch /tmp/glog-patches/
RUN d=/opt/toolchains/deps/glog-${GLOG_VER} && mkdir -p "$d/src" /tmp/dep-build \
 && curl -fsSL -o /tmp/dep.zip https://github.com/google/glog/archive/v${GLOG_VER}.zip \
 && echo "${GLOG_SHA256}  /tmp/dep.zip" | sha256sum -c - \
 && unzip -q /tmp/dep.zip -d /tmp/dep-unz && cp -a /tmp/dep-unz/glog-${GLOG_VER}/. "$d/src/" \
 && cd "$d/src" && for p in /tmp/glog-patches/*.patch; do patch -p1 < "$p"; done \
 && cd /tmp/dep-build \
 && cmake "$d/src" -DCMAKE_INSTALL_PREFIX="$d" -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release \
      -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF -DWITH_GFLAGS=ON -DWITH_UNWIND=OFF \
      -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_CXX_FLAGS="-O2 -g -gdwarf-3" \
 && make -j"$(nproc)" install \
 && cd / && rm -rf /tmp/dep-build /tmp/dep.zip /tmp/dep-unz /tmp/glog-patches && chmod -R a+rX "$d"
ENV GLOG_PREFIX=/opt/toolchains/deps/glog-0.5.0

# Eigen at the commit upstream pins (third_party/eigen3, see its repo macro), with its four patches;
# header-only, used by tachyon/math/finite_fields (the bn254::Fr the circom parsers need).
ARG EIGEN_COMMIT=0b51f763cbbd0ed08168f88972724329f0375498
ARG EIGEN_SHA256=70a3b0e357fc037740002f5097a15dba1ea0dde28d37f5d9c86f76a06626f4fc
COPY third_party/eigen3/*.patch /tmp/eigen-patches/
RUN d=/opt/toolchains/deps/eigen-${EIGEN_COMMIT} && mkdir -p "$d/src" \
 && curl -fsSL -o /tmp/dep.tgz https://storage.googleapis.com/mirror.tensorflow.org/gitlab.com/libeigen/eigen/-/archive/${EIGEN_COMMIT}/eigen-${EIGEN_COMMIT}.tar.gz \
 && echo "${EIGEN_SHA256}  /tmp/dep.tgz" | sha256sum -c - \
 && tar -xzf /tmp/dep.tgz -C "$d/src" --strip-components=1 \
 && cd "$d/src" && for p in add_sfinae_to_scalar_random_op add_sfinae_to_num_traits use_faster_constant_method allow_field_inverse; do \
      patch -p1 < /tmp/eigen-patches/$p.patch; done \
 && cd / && rm -rf /tmp/dep.tgz /tmp/eigen-patches && chmod -R a+rX "$d"
ENV EIGEN_DIR=/opt/toolchains/deps/eigen-0b51f763cbbd0ed08168f88972724329f0375498/src

USER mayhem
WORKDIR /mayhem
COPY --chown=2000:2000 . /mayhem

RUN if [ -x /opt/mayhem/ccache/prefill ]; then /opt/mayhem/ccache/prefill bash mayhem/build.sh; \
    else bash mayhem/build.sh; fi

RUN if [ -f mayhem/test.sh ]; then bash mayhem/test.sh; else echo "no mayhem/test.sh — repo ships no functional tests"; fi

LABEL org.opencontainers.image.source="${REPO_URL}" \
      org.opencontainers.image.revision="${COMMIT}" \
      rlenv.tier="commit" \
      rlenv.source_date_epoch="${SOURCE_DATE_EPOCH}" \
      rlenv.user="mayhem"

USER mayhem
WORKDIR /mayhem
