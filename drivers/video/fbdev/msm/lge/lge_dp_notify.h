#ifndef LGE_DP_NOTIFY_H
#define LGE_DP_NOTIFY_H

#include <linux/module.h>
#include <linux/extcon.h>

void register_dp_notify_node(void);
void tusb422_set_dp_notify_node(int val);

#endif /* LGE_DP_NOTIFY_H */
