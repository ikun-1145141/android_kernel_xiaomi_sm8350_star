// SPDX-License-Identifier: GPL-2.0
/*
 * Standalone SUSFS SELinux root-domain & credential glue for Linux 6.18.
 *
 * Unlike built-in KernelSU builds, LKM builds (ReSukiSU / BakaSU / official
 * KernelSU) inject their `ksu` / `su` SELinux types dynamically during boot,
 * after late_initcall. We therefore resolve and cache SIDs lazily from:
 *   1. selinux_policy_commit() -> schedules a kworker refresh (non-blocking)
 *   2. susfs_handle_sys_reboot() -> synchronous refresh + caller capture
 *   3. susfs_get_root_cred() callers -> synchronous refresh before cred build
 *
 * Hot-path predicates (susfs_is_current_ksu_domain / susfs_is_sid_ksu_domain)
 * only perform lock-free integer comparisons and never sleep or allocate.
 */
#include <linux/atomic.h>
#include <linux/cred.h>
#include <linux/init_task.h>
#include <linux/jiffies.h>
#include <linux/mutex.h>
#include <linux/slab.h>
#include <linux/string.h>
#include <linux/susfs.h>
#include <linux/workqueue.h>

#include "avc.h"
#include "objsec.h"
#include "security.h"

u32 susfs_ksu_sid __read_mostly;
u32 susfs_su_sid __read_mostly;
u32 susfs_magisk_sid __read_mostly;
u32 susfs_dyn_ksu_sid __read_mostly;
u32 susfs_init_sid __read_mostly;
u32 susfs_kernel_sid __read_mostly;
u32 susfs_zygote_sid __read_mostly;
u32 susfs_zygote_next_sid __read_mostly;
u32 susfs_priv_app_sid __read_mostly;

static DEFINE_MUTEX(susfs_sid_mutex);
static unsigned long susfs_sid_last_jiffies;

static void susfs_sid_refresh_fn(struct work_struct *work)
{
	susfs_refresh_sids(false);
}

static DECLARE_WORK(susfs_sid_refresh_work, susfs_sid_refresh_fn);

static void susfs_try_resolve_sid(const char *secctx, u32 *slot)
{
	u32 sid = 0;
	u32 old;
	int err;

	err = security_context_str_to_sid(secctx, &sid, GFP_KERNEL);
	if (err || !sid)
		return;

	old = READ_ONCE(*slot);
	if (old != sid) {
		WRITE_ONCE(*slot, sid);
		pr_info("susfs: cached sid %u for '%s'\n", sid, secctx);
	}
}

/*
 * Standard system/app domains that must never be misclassified as a custom
 * root/LKM domain if a uid==0 caller invokes SUSFS_MAGIC from one of them.
 */
static bool susfs_is_excluded_domain(const char *ctx)
{
	static const char * const excluded[] = {
		"u:r:kernel:",
		"u:r:init:",
		"u:r:vendor_init:",
		"u:r:shell:",
		"u:r:adbd:",
		"u:r:recovery:",
		"u:r:toolbox:",
		"u:r:ueventd:",
		"u:r:vold:",
		"u:r:logd:",
		"u:r:servicemanager:",
		"u:r:hwservicemanager:",
		"u:r:vndservicemanager:",
		"u:r:netd:",
		"u:r:system_server:",
		"u:r:zygote",
		"u:r:untrusted_app",
		"u:r:priv_app",
		"u:r:platform_app",
		"u:r:system_app",
		"u:r:isolated_app",
		"u:r:surfaceflinger:",
		"u:r:update_engine:",
		NULL
	};
	const char * const *p;

	if (!ctx)
		return true;
	for (p = excluded; *p; p++) {
		if (susfs_starts_with(ctx, *p))
			return true;
	}
	return false;
}

void susfs_refresh_sids(bool capture_caller)
{
	if (!selinux_initialized())
		return;

	mutex_lock(&susfs_sid_mutex);

	susfs_try_resolve_sid("u:r:ksu:s0", &susfs_ksu_sid);
	susfs_try_resolve_sid("u:r:su:s0", &susfs_su_sid);
	susfs_try_resolve_sid("u:r:magisk:s0", &susfs_magisk_sid);
	susfs_try_resolve_sid("u:r:init:s0", &susfs_init_sid);
	susfs_try_resolve_sid("u:r:kernel:s0", &susfs_kernel_sid);
	susfs_try_resolve_sid("u:r:zygote:s0", &susfs_zygote_sid);
	susfs_try_resolve_sid("u:r:zygote_next:s0", &susfs_zygote_next_sid);

	susfs_try_resolve_sid("u:r:priv_app:s0:c512,c768", &susfs_priv_app_sid);
	if (!READ_ONCE(susfs_priv_app_sid))
		susfs_try_resolve_sid("u:r:priv_app:s0", &susfs_priv_app_sid);

	if (capture_caller && current_uid().val == 0) {
		u32 caller_sid = current_sid();

		if (caller_sid &&
		    !susfs_is_sid_ksu_domain(caller_sid) &&
		    caller_sid != READ_ONCE(susfs_init_sid) &&
		    caller_sid != READ_ONCE(susfs_kernel_sid) &&
		    caller_sid != READ_ONCE(susfs_zygote_sid) &&
		    caller_sid != READ_ONCE(susfs_zygote_next_sid) &&
		    caller_sid != READ_ONCE(susfs_priv_app_sid)) {
			char *ctx = NULL;
			u32 ctx_len = 0;

			if (!security_sid_to_context(caller_sid, &ctx, &ctx_len)) {
				if (!susfs_is_excluded_domain(ctx)) {
					WRITE_ONCE(susfs_dyn_ksu_sid, caller_sid);
					pr_info("susfs: captured dynamic root domain sid %u ('%s')\n",
						caller_sid, ctx);
				}
				kfree(ctx);
			}
		}
	}

	mutex_unlock(&susfs_sid_mutex);
}

void susfs_schedule_sid_refresh(void)
{
	schedule_work(&susfs_sid_refresh_work);
}

bool susfs_is_sid_ksu_domain(u32 sid)
{
	u32 s;

	if (unlikely(!sid))
		return false;

	s = READ_ONCE(susfs_ksu_sid);
	if (s && sid == s)
		return true;

	s = READ_ONCE(susfs_su_sid);
	if (s && sid == s)
		return true;

	s = READ_ONCE(susfs_magisk_sid);
	if (s && sid == s)
		return true;

	s = READ_ONCE(susfs_dyn_ksu_sid);
	if (s && sid == s)
		return true;

	return false;
}

bool susfs_is_sid_equal(const struct cred *cred, u32 sid2)
{
	const struct cred_security_struct *crsec;

	if (!cred || !cred->security || !sid2)
		return false;

	crsec = selinux_cred(cred);
	return crsec && crsec->sid == sid2;
}

u32 susfs_get_sid_from_name(const char *secctx_name)
{
	u32 out_sid = 0;

	if (!secctx_name || !selinux_initialized())
		return 0;

	if (security_context_str_to_sid(secctx_name, &out_sid, GFP_KERNEL))
		return 0;

	return out_sid;
}

u32 susfs_get_current_sid(void)
{
	if (unlikely(!selinux_initialized()))
		return 0;
	return current_sid();
}

bool susfs_is_current_zygote_domain(void)
{
	u32 zsid = READ_ONCE(susfs_zygote_sid);

	return zsid && unlikely(susfs_get_current_sid() == zsid);
}

bool susfs_is_current_zygote_next_domain(void)
{
	u32 zsid = READ_ONCE(susfs_zygote_next_sid);

	return zsid && unlikely(susfs_get_current_sid() == zsid);
}

bool susfs_is_current_init_domain(void)
{
	u32 isid = READ_ONCE(susfs_init_sid);

	return isid && unlikely(susfs_get_current_sid() == isid);
}

bool susfs_is_current_ksu_domain(void)
{
	u32 sid;

	if (unlikely(!selinux_initialized()))
		return false;

	sid = current_sid();
	if (unlikely(!sid))
		return false;

	if (likely(READ_ONCE(susfs_ksu_sid) || READ_ONCE(susfs_su_sid) ||
		   READ_ONCE(susfs_magisk_sid) || READ_ONCE(susfs_dyn_ksu_sid)))
		return susfs_is_sid_ksu_domain(sid);

	/*
	 * No root SID cached yet. Never sleep, lock a mutex, or allocate here
	 * because callers may be in atomic, RCU, or locked contexts (e.g.,
	 * get_anon_bdev, selinux_policy_commit, status_lock). Kick an async
	 * refresh work item at most once per second while uid == 0.
	 */
	if (unlikely(current_uid().val == 0)) {
		unsigned long now = jiffies;
		unsigned long last = READ_ONCE(susfs_sid_last_jiffies);

		if ((!last || time_after(now, last + HZ)) &&
		    cmpxchg(&susfs_sid_last_jiffies, last, now) == last)
			schedule_work(&susfs_sid_refresh_work);
	}
	return false;
}

/*
 * Allocate a fresh root credential (refcount == 1) and, when a root SELinux
 * domain SID (ksu/su/magisk/dynamic) is cached, stamp its cred_security_struct
 * via the 6.18 selinux_cred() API. Falls back gracefully to plain
 * prepare_kernel_cred(&init_task) if no root SID is available yet.
 * Caller must drop the returned cred with put_cred().
 */
struct cred *susfs_get_root_cred(void)
{
	struct cred *cred;
	u32 target_sid;

	cred = prepare_kernel_cred(&init_task);
	if (!cred)
		return NULL;

	if (!selinux_initialized())
		return cred;

	target_sid = READ_ONCE(susfs_ksu_sid);
	if (!target_sid)
		target_sid = READ_ONCE(susfs_su_sid);
	if (!target_sid)
		target_sid = READ_ONCE(susfs_magisk_sid);
	if (!target_sid)
		target_sid = READ_ONCE(susfs_dyn_ksu_sid);

	if (target_sid && cred->security) {
		struct cred_security_struct *crsec = selinux_cred(cred);

		if (crsec) {
			crsec->sid = target_sid;
			crsec->osid = target_sid;
			crsec->exec_sid = 0;
			crsec->create_sid = 0;
			crsec->keycreate_sid = 0;
			crsec->sockcreate_sid = 0;
		}
	}

	return cred;
}
