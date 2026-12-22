/*
 * Copyright 2019 The Android Open Source Project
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

// The panel's Codec2 service: AOSP's sample vendor service
// (frameworks/av/media/codec2/hal/services/vendor.cpp), AIDL only, with the
// video decoders of C2VideoDecoder.

#define LOG_TAG "android.hardware.media.c2-service.nspanel"
#include <android-base/logging.h>
#include <log/log.h>

#include <C2Component.h>
#include <C2Config.h>
#include <util/C2InterfaceHelper.h>

#include <android/binder_manager.h>
#include <android/binder_process.h>
#include <codec2/aidl/ComponentStore.h>

#include <media/stagefright/foundation/MediaDefs.h>

extern "C" {
#include <libavutil/log.h>
}

#include "C2VideoDecoder.h"

namespace {

using namespace android;

// Several threads, so that a blocking call of one codec does not block others.
constexpr int kThreadCount = 8;

// Ranked before AOSP's software codecs (0x200).
constexpr uint32_t kRank = 0x100;

const C2VideoDecoderInfo kDecoders[] = {
        {"c2.nspanel.avc.decoder", MEDIA_MIMETYPE_VIDEO_AVC, AV_CODEC_ID_H264},
        {"c2.nspanel.hevc.decoder", MEDIA_MIMETYPE_VIDEO_HEVC, AV_CODEC_ID_HEVC},
        {"c2.nspanel.mpeg2.decoder", MEDIA_MIMETYPE_VIDEO_MPEG2, AV_CODEC_ID_MPEG2VIDEO},
        {"c2.nspanel.vp8.decoder", MEDIA_MIMETYPE_VIDEO_VP8, AV_CODEC_ID_VP8},
};

const C2VideoDecoderInfo* findDecoder(const C2String& name) {
    for (const C2VideoDecoderInfo& info : kDecoders) {
        if (name == info.name) {
            return &info;
        }
    }
    return nullptr;
}

class StoreImpl : public C2ComponentStore {
  public:
    StoreImpl()
        : mReflectorHelper(std::make_shared<C2ReflectorHelper>()), mInterface(mReflectorHelper) {}

    C2String getName() const override { return "default"; }

    c2_status_t createComponent(C2String name,
                                std::shared_ptr<C2Component>* const component) override {
        const C2VideoDecoderInfo* info = findDecoder(name);
        if (!info) {
            return C2_NOT_FOUND;
        }
        *component = std::make_shared<C2VideoDecoder>(
                info, std::make_shared<C2VideoDecodeInterface>(info, mReflectorHelper));
        return C2_OK;
    }

    c2_status_t createInterface(C2String name,
                                std::shared_ptr<C2ComponentInterface>* const interface) override {
        const C2VideoDecoderInfo* info = findDecoder(name);
        if (!info) {
            return C2_NOT_FOUND;
        }
        *interface = std::make_shared<SimpleInterface<C2VideoDecodeInterface>>(
                info->name, 0, std::make_shared<C2VideoDecodeInterface>(info, mReflectorHelper));
        return C2_OK;
    }

    std::vector<std::shared_ptr<const C2Component::Traits>> listComponents() override {
        std::vector<std::shared_ptr<const C2Component::Traits>> traits;
        for (const C2VideoDecoderInfo& info : kDecoders) {
            auto t = std::make_shared<C2Component::Traits>();
            t->name = info.name;
            t->domain = C2Component::DOMAIN_VIDEO;
            t->kind = C2Component::KIND_DECODER;
            t->mediaType = info.mediaType;
            t->rank = kRank;
            traits.push_back(t);
        }
        return traits;
    }

    c2_status_t copyBuffer(std::shared_ptr<C2GraphicBuffer> /* src */,
                           std::shared_ptr<C2GraphicBuffer> /* dst */) override {
        return C2_OMITTED;
    }

    c2_status_t query_sm(const std::vector<C2Param*>& stackParams,
                         const std::vector<C2Param::Index>& heapParamIndices,
                         std::vector<std::unique_ptr<C2Param>>* const heapParams) const override {
        return mInterface.query(stackParams, heapParamIndices, C2_MAY_BLOCK, heapParams);
    }

    c2_status_t config_sm(const std::vector<C2Param*>& params,
                          std::vector<std::unique_ptr<C2SettingResult>>* const failures) override {
        return mInterface.config(params, C2_MAY_BLOCK, failures);
    }

    std::shared_ptr<C2ParamReflector> getParamReflector() const override {
        return mReflectorHelper;
    }

    c2_status_t querySupportedParams_nb(
            std::vector<std::shared_ptr<C2ParamDescriptor>>* const params) const override {
        return mInterface.querySupportedParams(params);
    }

    c2_status_t querySupportedValues_sm(
            std::vector<C2FieldSupportedValuesQuery>& fields) const override {
        return mInterface.querySupportedValues(fields, C2_MAY_BLOCK);
    }

  private:
    // The store's parameters, as in AOSP's sample: buffers from the system
    // DMA-BUF heap.
    class Interface : public C2InterfaceHelper {
      public:
        explicit Interface(const std::shared_ptr<C2ReflectorHelper>& helper)
            : C2InterfaceHelper(helper) {
            setDerivedInstance(this);
            addParameter(DefineParam(mDmaBufUsageInfo, "dmabuf-usage")
                                 .withDefault(C2StoreDmaBufUsageInfo::AllocShared(128))
                                 .withFields({
                                         C2F(mDmaBufUsageInfo, m.usage)
                                                 .flags({C2MemoryUsage::CPU_READ |
                                                         C2MemoryUsage::CPU_WRITE}),
                                         C2F(mDmaBufUsageInfo, m.capacity)
                                                 .inRange(0, UINT32_MAX, 1024),
                                         C2F(mDmaBufUsageInfo, m.allocFlags).flags({}),
                                         C2F(mDmaBufUsageInfo, m.heapName).any(),
                                 })
                                 .withSetter(SetDmaBufUsage)
                                 .build());
        }

      private:
        static C2R SetDmaBufUsage(bool /* mayBlock */, C2P<C2StoreDmaBufUsageInfo>& me) {
            strncpy(me.set().m.heapName, "system", me.v.flexCount());
            me.set().m.allocFlags = 0;
            return C2R::Ok();
        }

        std::shared_ptr<C2StoreDmaBufUsageInfo> mDmaBufUsageInfo;
    };

    std::shared_ptr<C2ReflectorHelper> mReflectorHelper;
    Interface mInterface;
};

// FFmpeg's messages to the log, warnings and worse.
void logFFmpeg(void* /* avcl */, int level, const char* fmt, va_list args) {
    if (level > AV_LOG_WARNING) {
        return;
    }
    LOG_PRI_VA(level <= AV_LOG_ERROR ? ANDROID_LOG_ERROR : ANDROID_LOG_WARN, "ffmpeg", fmt, args);
}

}  // namespace

int main(int /* argc */, char** /* argv */) {
    av_log_set_callback(logFFmpeg);

    ABinderProcess_setThreadPoolMaxThreadCount(kThreadCount);
    ABinderProcess_startThreadPool();

    using namespace ::aidl::android::hardware::media::c2;
    std::shared_ptr<IComponentStore> store =
            ::ndk::SharedRefBase::make<utils::ComponentStore>(std::make_shared<StoreImpl>());
    const std::string name = std::string(IComponentStore::descriptor) + "/default";
    if (AServiceManager_addService(store->asBinder().get(), name.c_str()) != STATUS_OK) {
        LOG(FATAL) << "Cannot register " << name;
    }
    ABinderProcess_joinThreadPool();
    return EXIT_FAILURE;
}
