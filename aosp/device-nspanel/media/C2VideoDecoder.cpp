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

#define LOG_TAG "C2VideoDecoder"
#include <log/log.h>

#include <algorithm>
#include <cstring>

extern "C" {
#include <libavutil/hwcontext.h>
#include <libavutil/pixdesc.h>
}

#include <SimpleC2Interface.h>

#include "C2VideoDecoder.h"

namespace android {

C2VideoDecoder::C2VideoDecoder(const C2VideoDecoderInfo* info,
                               const std::shared_ptr<C2VideoDecodeInterface>& intf)
    : SimpleC2Component(
              std::make_shared<SimpleInterface<C2VideoDecodeInterface>>(info->name, 0, intf)),
      mInfo(info),
      mIntf(intf),
      mCtx(nullptr),
      mFrame(nullptr),
      mMapped(nullptr),
      mPacket(nullptr),
      mCodecOpened(false),
      mExtradataReady(false),
      mEOSSignalled(false) {}

C2VideoDecoder::~C2VideoDecoder() {
    onRelease();
}

c2_status_t C2VideoDecoder::initDecoder() {
    mCtx = avcodec_alloc_context3(nullptr);
    if (!mCtx) {
        ALOGE("initDecoder: avcodec_alloc_context3 failed");
        return C2_NO_MEMORY;
    }
    C2StreamPictureSizeInfo::output size(0u, 320, 240);
    if (c2_status_t err = mIntf->query({&size}, {}, C2_DONT_BLOCK, nullptr); err != C2_OK) {
        ALOGE("initDecoder: cannot query the picture size, err = %d", err);
    }
    mCtx->codec_type = AVMEDIA_TYPE_VIDEO;
    mCtx->codec_id = mInfo->codecId;
    mCtx->width = size.width;
    mCtx->height = size.height;
    return C2_OK;
}

// Decoded pictures in the video decoder's buffers when it can decode the stream,
// otherwise FFmpeg's software decoder's.
static enum AVPixelFormat getFormat(AVCodecContext* /* ctx */, const enum AVPixelFormat* formats) {
    for (const enum AVPixelFormat* f = formats; *f != AV_PIX_FMT_NONE; f++) {
        if (*f == AV_PIX_FMT_DRM_PRIME) {
            return *f;
        }
    }
    for (const enum AVPixelFormat* f = formats; *f != AV_PIX_FMT_NONE; f++) {
        if (!(av_pix_fmt_desc_get(*f)->flags & AV_PIX_FMT_FLAG_HWACCEL)) {
            ALOGW("getFormat: no hardware decoding for this stream, using %s",
                  av_get_pix_fmt_name(*f));
            return *f;
        }
    }
    return AV_PIX_FMT_NONE;
}

// Whether the hardware decodes pictures of this size: the VPU up to 1920 x 1088
// for H.264, MPEG-2 and VP8 (rockchip_vpu_hw.c), the HEVC decoder up to 1920
// pixels in either direction (rkvdec.c).
static bool fitsHardware(enum AVCodecID codecId, int width, int height) {
    if (codecId == AV_CODEC_ID_HEVC) {
        return width <= 1920 && height <= 1920;
    }
    return width <= 1920 && height <= 1088;
}

c2_status_t C2VideoDecoder::openDecoder() {
    if (mCodecOpened) {
        return C2_OK;
    }
    // Extradata cannot change once the decoder is open.
    mExtradataReady = true;

    const AVCodec* codec = avcodec_find_decoder(mCtx->codec_id);
    if (!codec) {
        ALOGE("openDecoder: no decoder for %s", avcodec_get_name(mCtx->codec_id));
        return C2_NOT_FOUND;
    }
    mCtx->workaround_bugs = 1;
    mCtx->error_concealment = 3;
    // In software on all cores otherwise.
    mCtx->thread_count = 0;
    if (!fitsHardware(mCtx->codec_id, mCtx->width, mCtx->height)) {
        ALOGW("openDecoder: %d x %d is too large for the hardware, decoding in software",
              mCtx->width, mCtx->height);
    } else if (int err = av_hwdevice_ctx_create(&mCtx->hw_device_ctx,
                                                AV_HWDEVICE_TYPE_V4L2REQUEST, nullptr, nullptr, 0);
               err == 0) {
        mCtx->get_format = getFormat;
        mCtx->thread_count = 1;
    } else {
        ALOGW("openDecoder: no V4L2 Request device (%s), decoding in software",
              av_err2str(err));
    }
    if (int err = avcodec_open2(mCtx, codec, nullptr); err < 0) {
        ALOGE("openDecoder: cannot open the decoder: %s", av_err2str(err));
        return C2_NO_INIT;
    }
    mCodecOpened = true;
    ALOGD("openDecoder: %s, %d x %d, hardware %s", avcodec_get_name(mCtx->codec_id),
          mCtx->width, mCtx->height, mCtx->hw_device_ctx ? "yes" : "no");

    mFrame = av_frame_alloc();
    mMapped = av_frame_alloc();
    if (!mFrame || !mMapped) {
        ALOGE("openDecoder: out of memory for frames");
        return C2_NO_MEMORY;
    }
    return C2_OK;
}

void C2VideoDecoder::deInitDecoder() {
    if (mCtx) {
        if (mCtx->extradata) {
            av_freep(&mCtx->extradata);
            mCtx->extradata_size = 0;
        }
        avcodec_free_context(&mCtx);
        mCodecOpened = false;
    }
    av_frame_free(&mFrame);
    av_frame_free(&mMapped);
    av_packet_free(&mPacket);
    mEOSSignalled = false;
    mExtradataReady = false;
    mPendingWorkQueue.clear();
}

c2_status_t C2VideoDecoder::processCodecConfig(C2ReadView* inBuffer) {
    if (mExtradataReady) {
        ALOGW("processCodecConfig: the decoder is already open, ignoring");
        return C2_OK;
    }
    const int size = mCtx->extradata_size + inBuffer->capacity();
    uint8_t* extradata = static_cast<uint8_t*>(
            av_realloc(mCtx->extradata, size + AV_INPUT_BUFFER_PADDING_SIZE));
    if (!extradata) {
        ALOGE("processCodecConfig: out of memory for extradata");
        return C2_NO_MEMORY;
    }
    memcpy(extradata + mCtx->extradata_size, inBuffer->data(), inBuffer->capacity());
    memset(extradata + size, 0, AV_INPUT_BUFFER_PADDING_SIZE);
    mCtx->extradata = extradata;
    mCtx->extradata_size = size;
    return C2_OK;
}

c2_status_t C2VideoDecoder::sendInputBuffer(C2ReadView* inBuffer, int64_t timestamp) {
    if (!mPacket && !(mPacket = av_packet_alloc())) {
        ALOGE("sendInputBuffer: out of memory for packets");
        return C2_NO_MEMORY;
    }
    const int size = inBuffer ? inBuffer->capacity() : 0;
    mPacket->data = inBuffer ? const_cast<uint8_t*>(inBuffer->data()) : nullptr;
    mPacket->size = size;
    mPacket->pts = timestamp;
    mPacket->dts = AV_NOPTS_VALUE;
    int err = avcodec_send_packet(mCtx, mPacket);
    av_packet_unref(mPacket);
    if (err == AVERROR(EAGAIN)) {
        // Frames must be read first.
        return C2_BAD_STATE;
    }
    if (err < 0 && err != AVERROR_EOF) {
        // A bad packet: skip it, not an error for the client.
        ALOGE("sendInputBuffer: cannot decode %d bytes: %s", size, av_err2str(err));
    }
    return C2_OK;
}

c2_status_t C2VideoDecoder::receiveFrame(bool* hasPicture) {
    int err = avcodec_receive_frame(mCtx, mFrame);
    *hasPicture = err == 0;
    if (err < 0 && err != AVERROR(EAGAIN) && err != AVERROR_EOF) {
        // Not an error for the client.
        ALOGE("receiveFrame: %s", av_err2str(err));
    }
    return C2_OK;
}

static void copyPlane(uint8_t* dst, int dstStride, const uint8_t* src, int srcStride, int width,
                      int height) {
    for (int y = 0; y < height; y++) {
        memcpy(dst + y * dstStride, src + y * srcStride, width);
    }
}

// Copies the picture, NV12 from the video decoder or planar 4:2:0 from FFmpeg's
// software decoder, into the block's YUV layout, semi-planar or planar.
c2_status_t C2VideoDecoder::copyFrame(C2GraphicView* outBuffer) {
    const AVFrame* src = mFrame;
    if (mFrame->format == AV_PIX_FMT_DRM_PRIME) {
        av_frame_unref(mMapped);
        mMapped->format = AV_PIX_FMT_NV12;
        if (int err = av_hwframe_map(mMapped, mFrame, AV_HWFRAME_MAP_READ); err < 0) {
            ALOGE("copyFrame: cannot map the picture: %s", av_err2str(err));
            return C2_CORRUPTED;
        }
        src = mMapped;
    }
    const bool srcSemiPlanar = src->format == AV_PIX_FMT_NV12;
    if (!srcSemiPlanar && src->format != AV_PIX_FMT_YUV420P &&
        src->format != AV_PIX_FMT_YUVJ420P) {
        ALOGE("copyFrame: unsupported picture format %s",
              av_get_pix_fmt_name(static_cast<AVPixelFormat>(src->format)));
        return C2_OMITTED;
    }

    const C2PlanarLayout layout = outBuffer->layout();
    uint8_t* y = outBuffer->data()[C2PlanarLayout::PLANE_Y];
    uint8_t* u = outBuffer->data()[C2PlanarLayout::PLANE_U];
    uint8_t* v = outBuffer->data()[C2PlanarLayout::PLANE_V];
    const int yStride = layout.planes[C2PlanarLayout::PLANE_Y].rowInc;
    const int uStride = layout.planes[C2PlanarLayout::PLANE_U].rowInc;
    const int vStride = layout.planes[C2PlanarLayout::PLANE_V].rowInc;
    const int uvInc = layout.planes[C2PlanarLayout::PLANE_U].colInc;
    const bool dstSemiPlanar = uvInc == 2 && v == u + 1;
    const int width = src->width, height = src->height;
    const int cw = (width + 1) / 2, ch = (height + 1) / 2;

    copyPlane(y, yStride, src->data[0], src->linesize[0], width, height);
    if (srcSemiPlanar && dstSemiPlanar) {
        copyPlane(u, uStride, src->data[1], src->linesize[1], cw * 2, ch);
    } else if (srcSemiPlanar) {
        for (int r = 0; r < ch; r++) {
            const uint8_t* s = src->data[1] + r * src->linesize[1];
            uint8_t* du = u + r * uStride;
            uint8_t* dv = v + r * vStride;
            for (int c = 0; c < cw; c++) {
                du[c * uvInc] = s[2 * c];
                dv[c * uvInc] = s[2 * c + 1];
            }
        }
    } else {
        for (int r = 0; r < ch; r++) {
            const uint8_t* su = src->data[1] + r * src->linesize[1];
            const uint8_t* sv = src->data[2] + r * src->linesize[2];
            uint8_t* du = u + r * uStride;
            uint8_t* dv = v + r * vStride;
            for (int c = 0; c < cw; c++) {
                du[c * uvInc] = su[c];
                dv[c * uvInc] = sv[c];
            }
        }
    }
    av_frame_unref(mMapped);
    return C2_OK;
}

static void fillEmptyWork(const std::unique_ptr<C2Work>& work) {
    work->worklets.front()->output.flags =
            (C2FrameData::flags_t)(work->input.flags & C2FrameData::FLAG_END_OF_STREAM);
    work->worklets.front()->output.buffers.clear();
    work->worklets.front()->output.ordinal = work->input.ordinal;
    work->workletsProcessed = 1u;
    work->result = C2_OK;
}

void C2VideoDecoder::pushPendingWork(const std::unique_ptr<C2Work>& work) {
    const uint32_t outputDelay = mIntf->getOutputDelay();
    if (mPendingWorkQueue.size() >= outputDelay) {
        // Raise the output delay step-wise for H.264's and HEVC's reordering.
        uint32_t newOutputDelay = outputDelay;
        std::vector<std::unique_ptr<C2Param>> configUpdate;
        if (mCtx->codec_id == AV_CODEC_ID_H264 || mCtx->codec_id == AV_CODEC_ID_HEVC) {
            newOutputDelay = outputDelay >= 18u ? 34u : outputDelay >= 8u ? 18u : 8u;
        }
        if (newOutputDelay != outputDelay) {
            C2PortActualDelayTuning::output delay(newOutputDelay);
            std::vector<std::unique_ptr<C2SettingResult>> failures;
            if (mIntf->config({&delay}, C2_MAY_BLOCK, &failures) == C2_OK) {
                ALOGD("pushPendingWork: output delay now %u", newOutputDelay);
                configUpdate.push_back(C2Param::Copy(delay));
            } else {
                ALOGE("pushPendingWork: cannot set the output delay to %u", newOutputDelay);
            }
        }
        finish(mPendingWorkQueue.front().first,
               [&configUpdate](const std::unique_ptr<C2Work>& work) {
                   fillEmptyWork(work);
                   work->worklets.front()->output.configUpdate = std::move(configUpdate);
               });
        mPendingWorkQueue.pop_front();
    }
    mPendingWorkQueue.push_back(PendingWork(work->input.ordinal.frameIndex.peeku(),
                                            work->input.ordinal.timestamp.peeku()));
    std::sort(mPendingWorkQueue.begin(), mPendingWorkQueue.end(),
              [](const PendingWork& w1, const PendingWork& w2) { return w1.second < w2.second; });
}

void C2VideoDecoder::popPendingWork(const std::unique_ptr<C2Work>& work) {
    const uint64_t index = work->input.ordinal.frameIndex.peeku();
    auto it = std::find_if(mPendingWorkQueue.begin(), mPendingWorkQueue.end(),
                           [index](const PendingWork& w) { return w.first == index; });
    if (it != mPendingWorkQueue.end()) {
        mPendingWorkQueue.erase(it);
    }
    prunePendingWorksUntil(work);
}

// Finishes, without a picture, the works with an earlier timestamp than 'work'.
void C2VideoDecoder::prunePendingWorksUntil(const std::unique_ptr<C2Work>& work) {
    while (!mPendingWorkQueue.empty() &&
           mPendingWorkQueue.front().second < work->input.ordinal.timestamp.peeku()) {
        finish(mPendingWorkQueue.front().first, fillEmptyWork);
        mPendingWorkQueue.pop_front();
    }
}

c2_status_t C2VideoDecoder::onInit() {
    return initDecoder();
}

c2_status_t C2VideoDecoder::onStop() {
    return C2_OK;
}

void C2VideoDecoder::onReset() {
    deInitDecoder();
    initDecoder();
}

void C2VideoDecoder::onRelease() {
    deInitDecoder();
}

c2_status_t C2VideoDecoder::onFlush_sm() {
    if (mCtx && avcodec_is_open(mCtx)) {
        // The next picture must not depend on what came before the flush.
        avcodec_flush_buffers(mCtx);
        mEOSSignalled = false;
    }
    return C2_OK;
}

c2_status_t C2VideoDecoder::outputFrame(const std::unique_ptr<C2Work>& work,
                                        const std::shared_ptr<C2BlockPool>& pool) {
    std::vector<std::unique_ptr<C2Param>> configUpdate;
    if (static_cast<uint32_t>(mFrame->width) != mIntf->getWidth() ||
        static_cast<uint32_t>(mFrame->height) != mIntf->getHeight()) {
        ALOGD("outputFrame: picture size now %d x %d", mFrame->width, mFrame->height);
        C2StreamPictureSizeInfo::output size(0u, mFrame->width, mFrame->height);
        std::vector<std::unique_ptr<C2SettingResult>> failures;
        if (mIntf->config({&size}, C2_MAY_BLOCK, &failures) != C2_OK) {
            ALOGE("outputFrame: cannot set the picture size");
            return C2_CORRUPTED;
        }
        configUpdate.push_back(C2Param::Copy(size));
        mCtx->width = mFrame->width;
        mCtx->height = mFrame->height;
    }

    std::shared_ptr<C2GraphicBlock> block;
    if (c2_status_t err = pool->fetchGraphicBlock(
                mFrame->width, mFrame->height, HAL_PIXEL_FORMAT_YCBCR_420_888,
                {C2MemoryUsage::CPU_READ, C2MemoryUsage::CPU_WRITE}, &block);
        err != C2_OK) {
        ALOGE("outputFrame: cannot fetch a %d x %d block, err = %d", mFrame->width,
              mFrame->height, err);
        return C2_CORRUPTED;
    }
    C2GraphicView view = block->map().get();
    if (view.error() != C2_OK) {
        ALOGE("outputFrame: cannot map the block, err = %d", view.error());
        return C2_CORRUPTED;
    }
    if (c2_status_t err = copyFrame(&view); err != C2_OK) {
        return err;
    }

    std::shared_ptr<C2Buffer> buffer =
            createGraphicBuffer(std::move(block), C2Rect(mFrame->width, mFrame->height));
    buffer->setInfo(mIntf->getPixelFormatInfo());
    if (work && c2_cntr64_t(mFrame->best_effort_timestamp) == work->input.ordinal.frameIndex) {
        prunePendingWorksUntil(work);
        work->worklets.front()->output.configUpdate = std::move(configUpdate);
        work->worklets.front()->output.buffers.clear();
        work->worklets.front()->output.buffers.push_back(buffer);
        work->worklets.front()->output.ordinal = work->input.ordinal;
        work->workletsProcessed = 1u;
        work->result = C2_OK;
    } else {
        finish(mFrame->best_effort_timestamp,
               [buffer, &configUpdate, this](const std::unique_ptr<C2Work>& work) {
                   popPendingWork(work);
                   work->worklets.front()->output.configUpdate = std::move(configUpdate);
                   work->worklets.front()->output.flags = (C2FrameData::flags_t)0;
                   work->worklets.front()->output.buffers.clear();
                   work->worklets.front()->output.buffers.push_back(buffer);
                   work->worklets.front()->output.ordinal = work->input.ordinal;
                   work->workletsProcessed = 1u;
                   work->result = C2_OK;
               });
    }
    return C2_OK;
}

void C2VideoDecoder::process(const std::unique_ptr<C2Work>& work,
                             const std::shared_ptr<C2BlockPool>& pool) {
    const bool eos = work->input.flags & C2FrameData::FLAG_END_OF_STREAM;
    C2ReadView rView = mDummyReadView;
    size_t inSize = 0u;
    if (!work->input.buffers.empty()) {
        rView = work->input.buffers[0]->data().linearBlocks().front().map().get();
        inSize = rView.capacity();
        if (rView.error()) {
            ALOGE("process: cannot map the input, err = %d", rView.error());
            work->workletsProcessed = 0u;
            work->result = rView.error();
            return;
        }
    }
    if (mEOSSignalled) {
        ALOGE("process: work after the end of the stream");
        work->workletsProcessed = 0u;
        work->result = C2_BAD_VALUE;
        return;
    }

    // Every work is complete here: input and output pictures do not map 1:1,
    // and works waiting for a picture would stall the decoder. A work without
    // a picture yet waits in mPendingWorkQueue.
    work->result = C2_OK;
    work->worklets.front()->output.flags = (C2FrameData::flags_t)0;
    work->workletsProcessed = 0u;

    if (inSize || (eos && mCodecOpened)) {
        if (work->input.flags & C2FrameData::FLAG_CODEC_CONFIG) {
            work->workletsProcessed = 1u;
            work->result = processCodecConfig(&rView);
            return;
        }
        if (c2_status_t err = openDecoder(); err != C2_OK) {
            work->workletsProcessed = 1u;
            work->result = err;
            return;
        }
        bool inputConsumed = false;
        bool outputAvailable = true;
        while (!inputConsumed || outputAvailable) {
            if (!inputConsumed) {
                c2_status_t err = sendInputBuffer(inSize ? &rView : nullptr,
                                                  work->input.ordinal.frameIndex.peekll());
                if (err == C2_OK) {
                    inputConsumed = true;
                    outputAvailable = true;
                    work->input.buffers.clear();
                } else if (err != C2_BAD_STATE) {
                    work->workletsProcessed = 1u;
                    work->result = err;
                    return;
                }
            }
            if (outputAvailable) {
                bool hasPicture = false;
                receiveFrame(&hasPicture);
                if (!hasPicture) {
                    outputAvailable = false;
                } else if (c2_status_t err = outputFrame(work, pool); err != C2_OK) {
                    work->workletsProcessed = 1u;
                    work->result = err;
                    return;
                }
            }
        }
    }

    if (eos) {
        mEOSSignalled = true;
        work->worklets.front()->output.flags = C2FrameData::FLAG_END_OF_STREAM;
        work->workletsProcessed = 1u;
    }
    if (work->workletsProcessed == 0u) {
        pushPendingWork(work);
    }
}

c2_status_t C2VideoDecoder::drain(uint32_t drainMode, const std::shared_ptr<C2BlockPool>& pool) {
    if (drainMode == NO_DRAIN) {
        return C2_OK;
    }
    if (drainMode == DRAIN_CHAIN) {
        return C2_OMITTED;
    }
    if (!mCodecOpened) {
        return C2_OK;
    }
    c2_status_t err = sendInputBuffer(nullptr, 0);
    while (err == C2_OK) {
        bool hasPicture = false;
        err = receiveFrame(&hasPicture);
        if (!hasPicture) {
            break;
        }
        // Errors do not matter here: drain the decoder.
        outputFrame(nullptr, pool);
    }
    // Works whose pictures never came.
    while (!mPendingWorkQueue.empty()) {
        finish(mPendingWorkQueue.front().first, fillEmptyWork);
        mPendingWorkQueue.pop_front();
    }
    return C2_OK;
}

}  // namespace android
