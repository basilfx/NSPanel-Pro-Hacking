/* Bionic's copy of linux/videodev2.h leaves out the kernel's inline helpers. */
#pragma once
#ifndef __ASSEMBLER__
#include <sys/time.h>
#include <linux/types.h>
static inline __u64 v4l2_timeval_to_ns(const struct timeval *tv)
{
	return (__u64)tv->tv_sec * 1000000000ULL + tv->tv_usec * 1000;
}
#endif
