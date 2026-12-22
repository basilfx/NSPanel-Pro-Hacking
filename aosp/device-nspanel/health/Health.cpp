/*
 * Copyright (C) 2026 The Android Open Source Project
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

// The health HAL of the panel, which runs from the mains and has no battery
// (the kernel has no power supply for it). AOSP's health HAL
// (libhealth_aidl_impl), as Cuttlefish's in device/google/cuttlefish, with
// what AOSP recommends for a device without a battery.

#include <memory>

#include <android-base/logging.h>
#include <android/binder_interface_utils.h>
#include <health-impl/Health.h>
#include <health/utils.h>

using ::aidl::android::hardware::health::BatteryStatus;
using ::aidl::android::hardware::health::HalHealthLoop;
using ::aidl::android::hardware::health::Health;
using ::aidl::android::hardware::health::HealthInfo;
using ::android::hardware::health::InitHealthdConfig;
using ::ndk::SharedRefBase;

namespace aidl::android::hardware::health {

class HealthImpl : public Health {
  public:
    using Health::Health;

  protected:
    void UpdateHealthInfo(HealthInfo* health_info) override;
};

// Mains power, no battery, as AOSP recommends: battery not present, status
// unknown. The level is 100 all the same, as BatteryStats only counts a
// plugged-in device as charging from 90% on, which jobs that need charging
// (such as ART's background dexopt) wait for.
void HealthImpl::UpdateHealthInfo(HealthInfo* health_info) {
    health_info->chargerAcOnline = true;
    health_info->batteryPresent = false;
    health_info->batteryStatus = BatteryStatus::UNKNOWN;
    health_info->batteryLevel = 100;
}

}  // namespace aidl::android::hardware::health

int main() {
    using ::aidl::android::hardware::health::HealthImpl;
    // No charger mode: the panel has nothing to charge.
    auto config = std::make_unique<healthd_config>();
    InitHealthdConfig(config.get());
    auto binder = SharedRefBase::make<HealthImpl>("default", std::move(config));
    auto hal_health_loop = std::make_shared<HalHealthLoop>(binder, binder);
    return hal_health_loop->StartLoop();
}
