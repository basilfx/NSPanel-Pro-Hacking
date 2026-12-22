/*
 * Copyright (C) 2020 The Android Open Source Project
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

// AOSP's example power HAL (hardware/interfaces/power/aidl/default), which
// does nothing, with a boost while the panel is touched, as GloDroid's power
// HAL does it. The governors (schedutil, and simple_ondemand for the GPU) only
// follow the load, so a scroll ran with the GPU at 200 of its 400 MHz.

#include "Power.h"

#include <android-base/file.h>
#include <android-base/logging.h>
#include <android-base/parseint.h>
#include <android-base/strings.h>
#include <android-base/unique_fd.h>
#include <fcntl.h>
#include <glob.h>

#include <algorithm>
#include <thread>

namespace aidl {
namespace android {
namespace hardware {
namespace power {
namespace impl {
namespace nspanel {

using namespace std::chrono_literals;
using ::android::base::ParseUint;
using ::android::base::ReadFileToString;
using ::android::base::Split;
using ::android::base::Trim;
using ::android::base::unique_fd;
using ::android::base::WriteStringToFd;

using ndk::ScopedAStatus;

// How long a touch keeps the boost: long enough for the scroll or fling that
// follows the finger. The framework repeats the hint every 100 ms while the
// panel is touched.
constexpr std::chrono::milliseconds kInteractionBoost = 500ms;

static std::vector<std::string> findPaths(const char* pattern) {
    std::vector<std::string> paths;
    glob_t g;
    if (glob(pattern, 0, nullptr, &g) == 0) {
        paths.assign(g.gl_pathv, g.gl_pathv + g.gl_pathc);
    }
    globfree(&g);
    return paths;
}

static std::string readValue(const std::string& path) {
    std::string value;
    ReadFileToString(path, &value);
    return Trim(value);
}

Booster::Booster() {
    // CPUs: the hardware limits of each frequency policy.
    for (const auto& policy : findPaths("/sys/devices/system/cpu/cpufreq/policy*")) {
        mLimits.push_back({policy + "/scaling_min_freq", readValue(policy + "/cpuinfo_min_freq"),
                           readValue(policy + "/cpuinfo_max_freq")});
    }

    // GPU: the lowest and highest frequency of each devfreq device.
    for (const auto& device : findPaths("/sys/class/devfreq/*")) {
        std::vector<uint64_t> freqs;
        for (const auto& s : Split(readValue(device + "/available_frequencies"), " ")) {
            uint64_t freq;
            if (ParseUint(s, &freq)) freqs.push_back(freq);
        }
        if (freqs.empty()) continue;
        auto [lowest, highest] = std::minmax_element(freqs.begin(), freqs.end());
        mLimits.push_back({device + "/min_freq", std::to_string(*lowest),
                           std::to_string(*highest)});
    }

    for (const auto& limit : mLimits) {
        LOG(INFO) << "Boosting " << limit.path << " from " << limit.normal << " to "
                  << limit.boost;
    }

    // Also undoes a boost left behind by a crash. The service never stops,
    // and neither does the thread.
    apply(false);
    std::thread([this] { run(); }).detach();
}

void Booster::boostFor(std::chrono::milliseconds duration) {
    auto end = std::chrono::steady_clock::now() + duration;
    std::lock_guard lock(mLock);
    if (end > mEnd) {
        mEnd = end;
        mWake.notify_one();
    }
}

void Booster::setHeld(bool held) {
    std::lock_guard lock(mLock);
    mHeld = held;
    mWake.notify_one();
}

void Booster::run() {
    std::unique_lock lock(mLock);
    bool boosted = false;
    for (;;) {
        bool active = mHeld || mEnd > std::chrono::steady_clock::now();
        if (active != boosted) {
            boosted = active;
            apply(boosted);
        }
        if (boosted && !mHeld) {
            mWake.wait_until(lock, mEnd);
        } else {
            mWake.wait(lock);
        }
    }
}

void Booster::apply(bool boosted) {
    LOG(VERBOSE) << "Boost " << boosted;
    for (const auto& limit : mLimits) {
        unique_fd fd(open(limit.path.c_str(), O_WRONLY | O_CLOEXEC));
        if (fd == -1 || !WriteStringToFd(boosted ? limit.boost : limit.normal, fd)) {
            PLOG(ERROR) << "Cannot write " << limit.path;
        }
    }
}

ScopedAStatus Power::setMode(Mode type, bool enabled) {
    LOG(VERBOSE) << "Power setMode: " << static_cast<int32_t>(type) << " to: " << enabled;
    if (type == Mode::LAUNCH) {
        mBooster.setHeld(enabled);
    }
    return ScopedAStatus::ok();
}

ScopedAStatus Power::isModeSupported(Mode type, bool* _aidl_return) {
    LOG(INFO) << "Power isModeSupported: " << static_cast<int32_t>(type);
    *_aidl_return = type == Mode::LAUNCH;
    return ScopedAStatus::ok();
}

ScopedAStatus Power::setBoost(Boost type, int32_t durationMs) {
    LOG(VERBOSE) << "Power setBoost: " << static_cast<int32_t>(type)
                 << ", duration: " << durationMs;
    if (type == Boost::INTERACTION) {
        mBooster.boostFor(std::max(std::chrono::milliseconds(durationMs), kInteractionBoost));
    }
    return ScopedAStatus::ok();
}

ScopedAStatus Power::isBoostSupported(Boost type, bool* _aidl_return) {
    LOG(INFO) << "Power isBoostSupported: " << static_cast<int32_t>(type);
    *_aidl_return = type == Boost::INTERACTION;
    return ScopedAStatus::ok();
}

// No hint sessions: apps would report the work of every frame over binder, to
// a HAL that does nothing with it.
ScopedAStatus Power::createHintSession(int32_t, int32_t, const std::vector<int32_t>&, int64_t,
                                       std::shared_ptr<IPowerHintSession>* _aidl_return) {
    *_aidl_return = nullptr;
    return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ScopedAStatus Power::createHintSessionWithConfig(int32_t, int32_t, const std::vector<int32_t>&,
                                                 int64_t, SessionTag, SessionConfig*,
                                                 std::shared_ptr<IPowerHintSession>* _aidl_return) {
    *_aidl_return = nullptr;
    return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ScopedAStatus Power::getHintSessionPreferredRate(int64_t* outNanoseconds) {
    *outNanoseconds = -1;
    return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ScopedAStatus Power::getSessionChannel(int32_t, int32_t, ChannelConfig*) {
    return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ScopedAStatus Power::closeSessionChannel(int32_t, int32_t) {
    return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

// What setMode, setBoost and the calls above support, in one answer.
ScopedAStatus Power::getSupportInfo(SupportInfo* _aidl_return) {
    *_aidl_return = {.usesSessions = false,
                     .modes = int64_t(1) << static_cast<int32_t>(Mode::LAUNCH),
                     .boosts = int64_t(1) << static_cast<int32_t>(Boost::INTERACTION),
                     .sessionHints = 0,
                     .sessionModes = 0,
                     .sessionTags = 0,
                     .compositionData = {.isSupported = false,
                                         .disableGpuFences = false,
                                         .maxBatchSize = 1,
                                         .alwaysBatch = false},
                     .headroom = {.isCpuSupported = false,
                                  .isGpuSupported = false,
                                  .cpuMinIntervalMillis = 0,
                                  .gpuMinIntervalMillis = 0}};
    return ScopedAStatus::ok();
}

ScopedAStatus Power::getCpuHeadroom(const CpuHeadroomParams&, CpuHeadroomResult*) {
    return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ScopedAStatus Power::getGpuHeadroom(const GpuHeadroomParams&, GpuHeadroomResult*) {
    return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ScopedAStatus Power::sendCompositionData(const std::vector<CompositionData>&) {
    return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

ScopedAStatus Power::sendCompositionUpdate(const CompositionUpdate&) {
    return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

}  // namespace nspanel
}  // namespace impl
}  // namespace power
}  // namespace hardware
}  // namespace android
}  // namespace aidl
