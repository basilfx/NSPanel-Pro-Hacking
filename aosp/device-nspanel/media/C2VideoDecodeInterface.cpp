/*
 * Copyright 2022 Michael Goffioul <michael.goffioul@gmail.com>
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

#define LOG_TAG "C2VideoDecodeInterface"
#include <log/log.h>

#include <media/stagefright/foundation/MediaDefs.h>

#include "C2VideoDecodeInterface.h"

namespace android {

// The largest pictures: those that the hardware cannot decode, larger than
// media_codecs.xml declares, are decoded in software (C2VideoDecoder::
// openDecoder), for clients that choose a decoder by its type only.
constexpr uint32_t kMaxWidth = 4096;
constexpr uint32_t kMaxHeight = 4096;

C2VideoDecodeInterface::C2VideoDecodeInterface(const C2VideoDecoderInfo* info,
                                               const std::shared_ptr<C2ReflectorHelper>& helper)
    : SimpleInterface<void>::BaseParams(helper, info->name, C2Component::KIND_DECODER,
                                        C2Component::DOMAIN_VIDEO, info->mediaType) {
    noPrivateBuffers();
    noInputReferences();
    noOutputReferences();
    noInputLatency();
    noTimeStretch();
    setDerivedInstance(this);

    addParameter(DefineParam(mAttrib, C2_PARAMKEY_COMPONENT_ATTRIBUTES)
                         .withConstValue(new C2ComponentAttributesSetting(
                                 C2Component::ATTRIB_IS_TEMPORAL))
                         .build());

    const bool hevc = strcasecmp(info->mediaType, MEDIA_MIMETYPE_VIDEO_HEVC) == 0;
    addParameter(DefineParam(mSize, C2_PARAMKEY_PICTURE_SIZE)
                         .withDefault(new C2StreamPictureSizeInfo::output(0u, 320, 240))
                         .withFields({
                                 C2F(mSize, width).inRange(16, kMaxWidth, 2),
                                 C2F(mSize, height).inRange(16, kMaxHeight, 2),
                         })
                         .withSetter(SizeSetter)
                         .build());

    if (strcasecmp(info->mediaType, MEDIA_MIMETYPE_VIDEO_AVC) == 0) {
        // Grows with the stream's reordering (C2VideoDecoder::pushPendingWork).
        addParameter(DefineParam(mActualOutputDelay, C2_PARAMKEY_OUTPUT_DELAY)
                             .withDefault(new C2PortActualDelayTuning::output(8u))
                             .withFields({C2F(mActualOutputDelay, value).inRange(0, 34u)})
                             .withSetter(Setter<decltype(*mActualOutputDelay)>::StrictValueWithNoDeps)
                             .build());
        addParameter(
                DefineParam(mProfileLevel, C2_PARAMKEY_PROFILE_LEVEL)
                        .withDefault(new C2StreamProfileLevelInfo::input(
                                0u, C2Config::PROFILE_AVC_CONSTRAINED_BASELINE,
                                C2Config::LEVEL_AVC_4_2))
                        .withFields({
                                C2F(mProfileLevel, profile)
                                        .oneOf({C2Config::PROFILE_AVC_CONSTRAINED_BASELINE,
                                                C2Config::PROFILE_AVC_BASELINE,
                                                C2Config::PROFILE_AVC_MAIN,
                                                C2Config::PROFILE_AVC_CONSTRAINED_HIGH,
                                                C2Config::PROFILE_AVC_PROGRESSIVE_HIGH,
                                                C2Config::PROFILE_AVC_HIGH}),
                                C2F(mProfileLevel, level)
                                        .oneOf({C2Config::LEVEL_AVC_1, C2Config::LEVEL_AVC_1B,
                                                C2Config::LEVEL_AVC_1_1, C2Config::LEVEL_AVC_1_2,
                                                C2Config::LEVEL_AVC_1_3, C2Config::LEVEL_AVC_2,
                                                C2Config::LEVEL_AVC_2_1, C2Config::LEVEL_AVC_2_2,
                                                C2Config::LEVEL_AVC_3, C2Config::LEVEL_AVC_3_1,
                                                C2Config::LEVEL_AVC_3_2, C2Config::LEVEL_AVC_4,
                                                C2Config::LEVEL_AVC_4_1, C2Config::LEVEL_AVC_4_2}),
                        })
                        .withSetter(ProfileLevelSetter, mSize)
                        .build());
    } else if (hevc) {
        // Grows with the stream's reordering, as for H.264.
        addParameter(DefineParam(mActualOutputDelay, C2_PARAMKEY_OUTPUT_DELAY)
                             .withDefault(new C2PortActualDelayTuning::output(8u))
                             .withFields({C2F(mActualOutputDelay, value).inRange(0, 34u)})
                             .withSetter(Setter<decltype(*mActualOutputDelay)>::StrictValueWithNoDeps)
                             .build());
        // Main only: the decoder writes 8 bits (no Main 10).
        addParameter(
                DefineParam(mProfileLevel, C2_PARAMKEY_PROFILE_LEVEL)
                        .withDefault(new C2StreamProfileLevelInfo::input(
                                0u, C2Config::PROFILE_HEVC_MAIN, C2Config::LEVEL_HEVC_MAIN_4_1))
                        .withFields({
                                C2F(mProfileLevel, profile)
                                        .oneOf({C2Config::PROFILE_HEVC_MAIN,
                                                C2Config::PROFILE_HEVC_MAIN_STILL}),
                                C2F(mProfileLevel, level)
                                        .oneOf({C2Config::LEVEL_HEVC_MAIN_1,
                                                C2Config::LEVEL_HEVC_MAIN_2,
                                                C2Config::LEVEL_HEVC_MAIN_2_1,
                                                C2Config::LEVEL_HEVC_MAIN_3,
                                                C2Config::LEVEL_HEVC_MAIN_3_1,
                                                C2Config::LEVEL_HEVC_MAIN_4,
                                                C2Config::LEVEL_HEVC_MAIN_4_1,
                                                C2Config::LEVEL_HEVC_MAIN_5,
                                                C2Config::LEVEL_HEVC_MAIN_5_1,
                                                C2Config::LEVEL_HEVC_HIGH_4,
                                                C2Config::LEVEL_HEVC_HIGH_4_1,
                                                C2Config::LEVEL_HEVC_HIGH_5,
                                                C2Config::LEVEL_HEVC_HIGH_5_1}),
                        })
                        .withSetter(ProfileLevelSetter, mSize)
                        .build());
    } else if (strcasecmp(info->mediaType, MEDIA_MIMETYPE_VIDEO_MPEG2) == 0) {
        addParameter(DefineParam(mActualOutputDelay, C2_PARAMKEY_OUTPUT_DELAY)
                             .withConstValue(new C2PortActualDelayTuning::output(3u))
                             .build());
        addParameter(DefineParam(mProfileLevel, C2_PARAMKEY_PROFILE_LEVEL)
                             .withDefault(new C2StreamProfileLevelInfo::input(
                                     0u, C2Config::PROFILE_MP2V_SIMPLE, C2Config::LEVEL_MP2V_HIGH))
                             .withFields({
                                     C2F(mProfileLevel, profile)
                                             .oneOf({C2Config::PROFILE_MP2V_SIMPLE,
                                                     C2Config::PROFILE_MP2V_MAIN}),
                                     C2F(mProfileLevel, level)
                                             .oneOf({C2Config::LEVEL_MP2V_LOW,
                                                     C2Config::LEVEL_MP2V_MAIN,
                                                     C2Config::LEVEL_MP2V_HIGH_1440,
                                                     C2Config::LEVEL_MP2V_HIGH}),
                             })
                             .withSetter(ProfileLevelSetter, mSize)
                             .build());
    } else {
        // VP8: no reordering, one frame in the decoder and one being copied.
        addParameter(DefineParam(mActualOutputDelay, C2_PARAMKEY_OUTPUT_DELAY)
                             .withConstValue(new C2PortActualDelayTuning::output(2u))
                             .build());
    }

    helper->addStructDescriptors<C2ChromaOffsetStruct>();
    std::shared_ptr<C2StreamColorInfo::output> colorInfo = C2StreamColorInfo::output::AllocShared(
            {C2ChromaOffsetStruct::ITU_YUV_420_0()}, 0u, 8u /* bitDepth */, C2Color::YUV_420);
    addParameter(DefineParam(mColorInfo, C2_PARAMKEY_CODED_COLOR_INFO)
                         .withConstValue(colorInfo)
                         .build());

    addParameter(DefineParam(mPixelFormat, C2_PARAMKEY_PIXEL_FORMAT)
                         .withConstValue(new C2StreamPixelFormatInfo::output(
                                 0u, HAL_PIXEL_FORMAT_YCBCR_420_888))
                         .build());

    addParameter(DefineParam(mConsumerUsage, C2_PARAMKEY_OUTPUT_STREAM_USAGE)
                         .withDefault(new C2StreamUsageTuning::output(
                                 0u, GRALLOC_USAGE_HW_TEXTURE | GRALLOC_USAGE_HW_COMPOSER))
                         .withFields({C2F(mConsumerUsage, value).any()})
                         .withSetter(Setter<decltype(*mConsumerUsage)>::StrictValueWithNoDeps)
                         .build());
}

C2R C2VideoDecodeInterface::SizeSetter(bool /* mayBlock */,
                                       const C2P<C2StreamPictureSizeInfo::output>& oldMe,
                                       C2P<C2StreamPictureSizeInfo::output>& me) {
    C2R res = C2R::Ok();
    if (!me.F(me.v.width).supportsAtAll(me.v.width)) {
        res = res.plus(C2SettingResultBuilder::BadValue(me.F(me.v.width)));
        me.set().width = oldMe.v.width;
    }
    if (!me.F(me.v.height).supportsAtAll(me.v.height)) {
        res = res.plus(C2SettingResultBuilder::BadValue(me.F(me.v.height)));
        me.set().height = oldMe.v.height;
    }
    return res;
}

C2R C2VideoDecodeInterface::ProfileLevelSetter(
        bool /* mayBlock */, C2P<C2StreamProfileLevelInfo::input>& /* me */,
        const C2P<C2StreamPictureSizeInfo::output>& /* size */) {
    return C2R::Ok();
}

}  // namespace android
