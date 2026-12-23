/*
 * Copyright (C) 2021 The Android Open Source Project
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

// The base classes of AOSP's example sensors HAL (hardware/interfaces/
// sensors/aidl/default/Sensor.cpp), and the panel's light and proximity
// sensor.

#include "Sensor.h"

#include <android-base/file.h>
#include <android-base/parsedouble.h>
#include <android-base/parseint.h>
#include <android-base/strings.h>
#include <log/log.h>
#include "utils/SystemClock.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <dirent.h>
#include <sched.h>

using ::ndk::ScopedAStatus;

namespace aidl {
namespace android {
namespace hardware {
namespace sensors {

static constexpr int32_t kDefaultMaxDelayUs = 10 * 1000 * 1000;

Sensor::Sensor(ISensorsEventCallback* callback)
    : mIsEnabled(false),
      mSamplingPeriodNs(0),
      mLastSampleTimeNs(0),
      mCallback(callback),
      mMode(OperationMode::NORMAL) {
    mRunThread = std::thread(startThread, this);
}

Sensor::~Sensor() {
    std::unique_lock<std::mutex> lock(mRunMutex);
    mStopThread = true;
    mIsEnabled = false;
    mWaitCV.notify_all();
    lock.release();
    mRunThread.join();
}

const SensorInfo& Sensor::getSensorInfo() const {
    return mSensorInfo;
}

void Sensor::batch(int64_t samplingPeriodNs) {
    if (samplingPeriodNs < mSensorInfo.minDelayUs * 1000LL) {
        samplingPeriodNs = mSensorInfo.minDelayUs * 1000LL;
    } else if (samplingPeriodNs > mSensorInfo.maxDelayUs * 1000LL) {
        samplingPeriodNs = mSensorInfo.maxDelayUs * 1000LL;
    }

    if (mSamplingPeriodNs != samplingPeriodNs) {
        mSamplingPeriodNs = samplingPeriodNs;
        // Wake up the 'run' thread to check if a new event should be generated now
        mWaitCV.notify_all();
    }
}

void Sensor::activate(bool enable) {
    if (mIsEnabled != enable) {
        std::unique_lock<std::mutex> lock(mRunMutex);
        mIsEnabled = enable;
        mWaitCV.notify_all();
    }
}

ScopedAStatus Sensor::flush() {
    // Only generate a flush complete event if the sensor is enabled and if the sensor is not a
    // one-shot sensor.
    if (!mIsEnabled ||
        (mSensorInfo.flags & static_cast<uint32_t>(SensorInfo::SENSOR_FLAG_BITS_ONE_SHOT_MODE))) {
        return ScopedAStatus::fromServiceSpecificError(
                static_cast<int32_t>(BnSensors::ERROR_BAD_VALUE));
    }

    // Note: If a sensor supports batching, write all of the currently batched events for the sensor
    // to the Event FMQ prior to writing the flush complete event.
    Event ev;
    ev.sensorHandle = mSensorInfo.sensorHandle;
    ev.sensorType = SensorType::META_DATA;
    EventPayload::MetaData meta = {
            .what = MetaDataEventType::META_DATA_FLUSH_COMPLETE,
    };
    ev.payload.set<EventPayload::Tag::meta>(meta);
    std::vector<Event> evs{ev};
    mCallback->postEvents(evs, isWakeUpSensor());

    return ScopedAStatus::ok();
}

void Sensor::startThread(Sensor* sensor) {
    sensor->run();
}

void Sensor::run() {
    std::unique_lock<std::mutex> runLock(mRunMutex);
    constexpr int64_t kNanosecondsInSeconds = 1000 * 1000 * 1000;

    struct sched_param params;
    // Set the thread to the lowest real-time priority.
    params.sched_priority = 1;
    if (sched_setscheduler(/*pid=*/0, SCHED_FIFO, &params)) {
        ALOGE("Unable to set SCHED_FIFO: error %s", strerror(errno));
    }
    while (!mStopThread) {
        if (!mIsEnabled || mMode == OperationMode::DATA_INJECTION) {
            mWaitCV.wait(runLock, [&] {
                return ((mIsEnabled && mMode == OperationMode::NORMAL) || mStopThread);
            });
        } else {
            timespec curTime;
            clock_gettime(CLOCK_BOOTTIME, &curTime);
            int64_t now = (curTime.tv_sec * kNanosecondsInSeconds) + curTime.tv_nsec;
            int64_t nextSampleTime = mLastSampleTimeNs + mSamplingPeriodNs;

            if (now >= nextSampleTime) {
                mLastSampleTimeNs = now;
                nextSampleTime = mLastSampleTimeNs + mSamplingPeriodNs;
                mCallback->postEvents(readEvents(), isWakeUpSensor());
            }

            mWaitCV.wait_for(runLock, std::chrono::nanoseconds(nextSampleTime - now));
        }
    }
}

bool Sensor::isWakeUpSensor() {
    return mSensorInfo.flags & static_cast<uint32_t>(SensorInfo::SENSOR_FLAG_BITS_WAKE_UP);
}

std::vector<Event> Sensor::readEvents() {
    std::vector<Event> events;
    Event event;
    event.sensorHandle = mSensorInfo.sensorHandle;
    event.sensorType = mSensorInfo.type;
    event.timestamp = ::android::elapsedRealtimeNano();
    memset(&event.payload, 0, sizeof(event.payload));
    readEventPayload(event.payload);
    events.push_back(event);
    return events;
}

void Sensor::setOperationMode(OperationMode mode) {
    if (mMode != mode) {
        std::unique_lock<std::mutex> lock(mRunMutex);
        mMode = mode;
        mWaitCV.notify_all();
    }
}

bool Sensor::supportsDataInjection() const {
    return mSensorInfo.flags & static_cast<uint32_t>(SensorInfo::SENSOR_FLAG_BITS_DATA_INJECTION);
}

ScopedAStatus Sensor::injectEvent(const Event& event) {
    if (event.sensorType == SensorType::ADDITIONAL_INFO) {
        return ScopedAStatus::ok();
        // When in OperationMode::NORMAL, SensorType::ADDITIONAL_INFO is used to push operation
        // environment data into the device.
    }

    if (!supportsDataInjection()) {
        return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
    }

    if (mMode == OperationMode::DATA_INJECTION) {
        mCallback->postEvents(std::vector<Event>{event}, isWakeUpSensor());
        return ScopedAStatus::ok();
    }

    return ScopedAStatus::fromServiceSpecificError(
            static_cast<int32_t>(BnSensors::ERROR_BAD_VALUE));
}

OnChangeSensor::OnChangeSensor(ISensorsEventCallback* callback)
    : Sensor(callback), mPreviousEventSet(false) {}

void OnChangeSensor::activate(bool enable) {
    Sensor::activate(enable);
    if (!enable) {
        mPreviousEventSet = false;
    }
}

std::vector<Event> OnChangeSensor::readEvents() {
    std::vector<Event> events = Sensor::readEvents();
    std::vector<Event> outputEvents;

    for (auto iter = events.begin(); iter != events.end(); ++iter) {
        Event ev = *iter;
        if (!mPreviousEventSet ||
            memcmp(&mPreviousEvent.payload, &ev.payload, sizeof(ev.payload)) != 0) {
            outputEvents.push_back(ev);
            mPreviousEvent = ev;
            mPreviousEventSet = true;
        }
    }
    return outputEvents;
}


// The STK33xx of the panel, an I2C device with the stk3310 IIO driver (the
// kernel's device tree), read from sysfs.
static constexpr char kSensorDevice[] = "/sys/devices/platform/ff1a0000.i2c/i2c-2/2-0047";

// The chip's gain and integration time, of light and proximity (ueventd.rc lets the HAL write
// them). The chip keeps what was set last until it loses power and the IIO driver does not set
// them, so they were the factory kernel's after the stock firmware and are the chip's own (the
// lowest gain, 6.4 lux a count) after a power cut. These are the factory kernel's: gain 3
// (0.1 lux a count) and 0.74 ms, for which the proximity thresholds and the brightness curve
// are set (docs/features.md).
static constexpr const char* kIioSettings[][2] = {
        {"in_illuminance_scale", "0.1"},
        {"in_illuminance_integration_time", "0.000741"},
        {"in_proximity_scale", "0.1"},
        {"in_proximity_integration_time", "0.000741"},
};

// The IIO device's directory, "iio:device<n>" below the I2C device, set to kIioSettings on
// first use.
static const std::string& getIioDirectory() {
    static const std::string directory = [] {
        std::unique_ptr<DIR, decltype(&closedir)> dir(opendir(kSensorDevice), closedir);
        if (dir != nullptr) {
            while (const dirent* entry = readdir(dir.get())) {
                if (::android::base::StartsWith(entry->d_name, "iio:device")) {
                    std::string path = std::string(kSensorDevice) + "/" + entry->d_name;
                    for (const auto& [name, value] : kIioSettings) {
                        if (!::android::base::WriteStringToFile(value, path + "/" + name)) {
                            ALOGE("Cannot set %s to %s: %s", name, value, strerror(errno));
                        }
                    }
                    return path;
                }
            }
        }
        ALOGE("No IIO device in %s", kSensorDevice);
        return std::string();
    }();
    return directory;
}

static bool readIioAttribute(const char* name, std::string* value) {
    if (getIioDirectory().empty() ||
        !::android::base::ReadFileToString(getIioDirectory() + "/" + name, value)) {
        return false;
    }
    *value = ::android::base::Trim(*value);
    return true;
}

static bool readIioInt(const char* name, int* value) {
    std::string text;
    return readIioAttribute(name, &text) && ::android::base::ParseInt(text, value);
}

static float readIioFloat(const char* name, float defaultValue) {
    std::string text;
    float value;
    if (!readIioAttribute(name, &text) || !::android::base::ParseFloat(text, &value)) {
        return defaultValue;
    }
    return value;
}

LightSensor::LightSensor(int32_t sensorHandle, ISensorsEventCallback* callback)
    : OnChangeSensor(callback), mScale(readIioFloat("in_illuminance_scale", 0.1f)), mLux(0.0f) {
    mSensorInfo.sensorHandle = sensorHandle;
    mSensorInfo.name = "STK33xx Light Sensor";
    mSensorInfo.vendor = "Sensortek";
    mSensorInfo.version = 1;
    mSensorInfo.type = SensorType::LIGHT;
    mSensorInfo.typeAsString = "";
    mSensorInfo.maxRange = 65535 * mScale;
    mSensorInfo.resolution = mScale;
    mSensorInfo.power = 0.1f;             // mA
    mSensorInfo.minDelayUs = 100 * 1000;  // microseconds
    mSensorInfo.maxDelayUs = kDefaultMaxDelayUs;
    mSensorInfo.fifoReservedEventCount = 0;
    mSensorInfo.fifoMaxEventCount = 0;
    mSensorInfo.requiredPermission = "";
    mSensorInfo.flags = static_cast<uint32_t>(SensorInfo::SENSOR_FLAG_BITS_ON_CHANGE_MODE);
};

void LightSensor::readEventPayload(EventPayload& payload) {
    int raw;
    if (readIioInt("in_illuminance_raw", &raw)) {
        mLux = raw * mScale;
    }
    payload.set<EventPayload::Tag::scalar>(mLux);
}

// The thresholds, from the panel in its place (docs/features.md). With nothing in front the reading
// is the background: the infrared reflected by the front glass, steady, and the infrared of the
// light in the room, about 56 at night and 72 in daylight. Someone standing in front of the
// panel adds 30 to 150, a hand 25 at 20 cm and 450 at 10 cm; someone walking past at a metre
// nothing. Near is a threshold above the background, and far a lower one. The background is
// the lowest reading since the sensor was enabled, from kBackground, and it rises by 1 for each
// kBackgroundRiseNs the reading stays above it, near or far: it follows daylight (or dust) up,
// and a lasting reading becomes far, also someone in front for minutes (about 7 at 150).
static constexpr int kBackground = 56;
static constexpr int64_t kBackgroundRiseNs = 5'000'000'000;

// The thresholds above the background for each sensitivity, which the approach app sets in
// nspanel.proximity.sensitivity (Settings, Display). Normal is the one measured in place: near
// at 30, far at 12. Low needs someone close in front of the panel; high sees someone further
// away, and stays clear of the background's noise of a few counts.
struct ProximityThresholds {
    const char* sensitivity;
    int nearAbove;
    int farAbove;
};
static constexpr ProximityThresholds kThresholds[] = {
        {"low", 60, 25},
        {"normal", 30, 12},
        {"high", 18, 8},
};
static constexpr const ProximityThresholds& kDefaultThresholds = kThresholds[1];

ProximitySensor::ProximitySensor(int32_t sensorHandle, ISensorsEventCallback* callback)
    : OnChangeSensor(callback),
      mNear(false),
      mBackground(kBackground),
      mAboveSinceNs(::android::elapsedRealtimeNano()),
      mSensitivity("nspanel.proximity.sensitivity"),
      mNearAbove(kDefaultThresholds.nearAbove),
      mFarAbove(kDefaultThresholds.farAbove) {
    mSensorInfo.sensorHandle = sensorHandle;
    mSensorInfo.name = "STK33xx Proximity Sensor";
    mSensorInfo.vendor = "Sensortek";
    mSensorInfo.version = 1;
    mSensorInfo.type = SensorType::PROXIMITY;
    mSensorInfo.typeAsString = "";
    mSensorInfo.maxRange = 5.0f;
    mSensorInfo.resolution = 5.0f;
    mSensorInfo.power = 0.1f;             // mA
    mSensorInfo.minDelayUs = 100 * 1000;  // microseconds
    mSensorInfo.maxDelayUs = kDefaultMaxDelayUs;
    mSensorInfo.fifoReservedEventCount = 0;
    mSensorInfo.fifoMaxEventCount = 0;
    mSensorInfo.requiredPermission = "";
    mSensorInfo.flags = static_cast<uint32_t>(SensorInfo::SENSOR_FLAG_BITS_ON_CHANGE_MODE |
                                              SensorInfo::SENSOR_FLAG_BITS_WAKE_UP);
};

void ProximitySensor::activate(bool enable) {
    {
        std::lock_guard<std::mutex> lock(mRunMutex);
        if (enable && !mIsEnabled) {
            mNear = false;
            mBackground = kBackground;
            mAboveSinceNs = ::android::elapsedRealtimeNano();
        }
    }
    OnChangeSensor::activate(enable);
}

void ProximitySensor::readEventPayload(EventPayload& payload) {
    // A changed sensitivity applies from this reading on; an unknown one is normal.
    bool changed = false;
    const char* sensitivity = mSensitivity.Get(&changed);
    if (changed) {
        const ProximityThresholds* thresholds = &kDefaultThresholds;
        for (const ProximityThresholds& t : kThresholds) {
            if (strcmp(sensitivity, t.sensitivity) == 0) {
                thresholds = &t;
            }
        }
        mNearAbove = thresholds->nearAbove;
        mFarAbove = thresholds->farAbove;
    }

    // The reflected infrared, higher when nearer; 0 is no measurement.
    int raw;
    if (readIioInt("in_proximity_raw", &raw) && raw != 0) {
        const int64_t now = ::android::elapsedRealtimeNano();
        if (raw <= mBackground) {
            mBackground = raw;
            mAboveSinceNs = now;
        } else if (now - mAboveSinceNs >= kBackgroundRiseNs) {
            mBackground++;
            mAboveSinceNs = now;
        }
        if (raw >= mBackground + mNearAbove) {
            mNear = true;
        } else if (raw <= mBackground + mFarAbove) {
            mNear = false;
        }
    }
    payload.set<EventPayload::Tag::scalar>(mNear ? 0.0f : mSensorInfo.maxRange);
}

}  // namespace sensors
}  // namespace hardware
}  // namespace android
}  // namespace aidl
