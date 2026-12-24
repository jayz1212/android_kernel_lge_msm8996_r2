#include <linux/extcon-provider.h>
#include <linux/platform_device.h>
#include "lge_dp_notify.h"

static const unsigned int dp_notify_cable[] = {
	EXTCON_DISP_DP,
	EXTCON_NONE,
};

static struct extcon_dev *dp_notify_edev;
static int dp_notify_state;

void register_dp_notify_node(void)
{
	dp_notify_edev = extcon_dev_allocate(dp_notify_cable);
	if (IS_ERR(dp_notify_edev)) {
		pr_err("%s: dp_notify extcon allocation failed\n", __func__);
		dp_notify_edev = NULL;
		return;
	}
	if (extcon_dev_register(dp_notify_edev) < 0) {
		pr_err("%s: dp_notify extcon registration failed\n", __func__);
		extcon_dev_free(dp_notify_edev);
		dp_notify_edev = NULL;
	}
}
EXPORT_SYMBOL(register_dp_notify_node);

void tusb422_set_dp_notify_node(int val)
{
	if (val != dp_notify_state) {
		dp_notify_state = val;
		if (dp_notify_edev)
			extcon_set_state_sync(dp_notify_edev, EXTCON_DISP_DP, !!val);
		pr_info("%s: DisplayPort notify state is changed to %d\n", __func__,
				dp_notify_state);
	}
}
EXPORT_SYMBOL(tusb422_set_dp_notify_node);
