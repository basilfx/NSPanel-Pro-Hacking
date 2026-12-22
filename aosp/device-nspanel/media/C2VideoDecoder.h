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

// A Codec2 video decoder with FFmpeg and the V4L2 Request API, for the
// panel's video decoder (a Hantro G1), from GloDroid's ffmpeg_codec2
// (C2FFMPEGVideoDecodeComponent). FFmpeg parses the stream and the hardware
// decodes it; each picture is copied from the decoder's buffer into the
// output block. Streams the hardware cannot decode fall back to FFmpeg's
// software decoder.

#pragma once

#include <deque>
#include <utility>

#include <SimpleC2Component.h>

#include "C2VideoDecodeInterface.h"

namespace android {

class C2VideoDecoder : public SimpleC2Component {
  public:
    C2VideoDecoder(const C2VideoDecoderInfo* info,
                   const std::shared_ptr<C2VideoDecodeInterface>& intf);
    virtual ~C2VideoDecoder();

  protected:
    c2_status_t onInit() override;
    c2_status_t onStop() override;
    void onReset() override;
    void onRelease() override;
    c2_status_t onFlush_sm() override;
    void process(const std::unique_ptr<C2Work>& work,
                 const std::shared_ptr<C2BlockPool>& pool) override;
    c2_status_t drain(uint32_t drainMode, const std::shared_ptr<C2BlockPool>& pool) override;

  private:
    // The frame index and timestamp of a work waiting for its picture.
    using PendingWork = std::pair<uint64_t, uint64_t>;

    c2_status_t initDecoder();
    c2_status_t openDecoder();
    void deInitDecoder();
    c2_status_t processCodecConfig(C2ReadView* inBuffer);
    c2_status_t sendInputBuffer(C2ReadView* inBuffer, int64_t timestamp);
    c2_status_t receiveFrame(bool* hasPicture);
    c2_status_t copyFrame(C2GraphicView* outBuffer);
    c2_status_t outputFrame(const std::unique_ptr<C2Work>& work,
                            const std::shared_ptr<C2BlockPool>& pool);

    void pushPendingWork(const std::unique_ptr<C2Work>& work);
    void popPendingWork(const std::unique_ptr<C2Work>& work);
    void prunePendingWorksUntil(const std::unique_ptr<C2Work>& work);

    const C2VideoDecoderInfo* mInfo;
    std::shared_ptr<C2VideoDecodeInterface> mIntf;
    AVCodecContext* mCtx;
    AVFrame* mFrame;
    AVFrame* mMapped;
    AVPacket* mPacket;
    bool mCodecOpened;
    bool mExtradataReady;
    bool mEOSSignalled;
    std::deque<PendingWork> mPendingWorkQueue;
};

}  // namespace android
