/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef _CAM_GPIO_COMPAT_H
#define _CAM_GPIO_COMPAT_H

/* Metadata used by the legacy Qualcomm camera resource manager. */
struct cam_gpio {
	unsigned int gpio;
	unsigned long flags;
	const char *label;
};

#endif
