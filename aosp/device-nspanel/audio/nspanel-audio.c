// SPDX-License-Identifier: Apache-2.0
//
// Sets up the sound card of the Sonoff NSPanel Pro (the RK817 codec) once at
// boot, for AOSP's audio HAL, which plays to card 0 but sets no mixer
// controls of its own beyond the master volume. The speaker is on the
// codec's class D output, which the "Playback Mux" switches to instead of
// the headphone pins (its default), which the panel has no use for.

#define LOG_TAG "nspanel-audio"

#include <log/log.h>
#include <string.h>
#include <tinyalsa/mixer.h>

static const unsigned int kCard = 0;
static const char kCardName[] = "NSPanel Pro";

static int set_enum(struct mixer* mixer, const char* name, const char* value) {
    struct mixer_ctl* ctl = mixer_get_ctl_by_name(mixer, name);
    if (ctl == NULL) {
        ALOGE("No control \"%s\"", name);
        return 1;
    }
    if (mixer_ctl_set_enum_by_string(ctl, value) != 0) {
        ALOGE("Cannot set \"%s\" to %s", name, value);
        return 1;
    }
    ALOGI("\"%s\" = %s", name, value);
    return 0;
}

int main(void) {
    struct mixer* mixer = mixer_open(kCard);
    if (mixer == NULL) {
        ALOGE("Cannot open the mixer of card %u", kCard);
        return 1;
    }
    // The HAL takes card 0 for granted: make sure that it is this one.
    const char* name = mixer_get_name(mixer);
    if (name == NULL || strcmp(name, kCardName) != 0) {
        ALOGE("Card %u is \"%s\", not \"%s\"", kCard, name ? name : "", kCardName);
        mixer_close(mixer);
        return 1;
    }
    int ret = set_enum(mixer, "Playback Mux", "SPK");
    mixer_close(mixer);
    return ret;
}
