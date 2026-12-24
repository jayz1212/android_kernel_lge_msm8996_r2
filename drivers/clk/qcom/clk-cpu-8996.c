// SPDX-License-Identifier: GPL-2.0
/*
 * Copyright (c) 2015-2016, The Linux Foundation. All rights reserved.
 *
 * Linux 4.19 CCF driver for Qualcomm MSM8996 / MSM8996Pro Kryo CPU and CBF
 * clocks (pwrcl_clk, perfcl_clk, cbf_clk, cpu_debug_mux).
 */

#include <linux/clk.h>
#include <linux/clk-provider.h>
#include <linux/delay.h>
#include <linux/err.h>
#include <linux/io.h>
#include <linux/iopoll.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_device.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <linux/spinlock.h>
#include <dt-bindings/clock/msm-clocks-8996.h>

#define XO_RATE_HZ		19200000UL
#define PLL_L_VAL_MASK		0x3ffU
#define PLL_LOCK_DET		BIT(31)
#define PLL_OUTCTRL		BIT(0)
#define PLL_BYPASSNL		BIT(1)
#define PLL_RESET_N		BIT(2)
#define PLL_LOCK_TIMEOUT_US	500

/* Primary Kryo cluster PLL offsets */
#define C_PLL_MODE		0x00
#define C_PLL_L_VAL		0x04
#define C_PLL_ALPHA		0x08
#define C_PLL_USER_CTL		0x10
#define C_PLL_STATUS		0x28

/* CBF PLL offsets */
#define CBF_PLL_MODE		0x00
#define CBF_PLL_L_VAL		0x08
#define CBF_PLL_ALPHA		0x10
#define CBF_PLL_USER_CTL	0x18
#define CBF_PLL_STATUS		0x28

/* Mux offsets */
#define APC_MUX_OFFSET		0x40
#define CBF_MUX_OFFSET		0x18
#define GFMUX_SRC_MASK		0x3U
#define GFMUX_SRC_AUX		0x1U
#define GFMUX_SRC_PLL		0x0U

struct cpu_8996_clk {
	struct clk_hw hw;
	void __iomem *pll_base;
	void __iomem *mux_base;
	u32 mode_off;
	u32 l_off;
	u32 alpha_off;
	u32 mux_off;
	u32 mux_pll_sel;
	unsigned long min_rate;
	unsigned long max_rate;
	spinlock_t lock;
};

#define to_cpu_8996_clk(_hw) container_of(_hw, struct cpu_8996_clk, hw)

struct cpu_8996_data {
	struct cpu_8996_clk pwrcl;
	struct cpu_8996_clk perfcl;
	struct cpu_8996_clk cbf;
	struct cpu_8996_clk debug_mux;
	bool is_pro;
	bool is_v3;
};

static unsigned long cpu_8996_recalc_rate(struct clk_hw *hw,
					  unsigned long parent_rate)
{
	struct cpu_8996_clk *c = to_cpu_8996_clk(hw);
	u32 l_val;

	if (!c->pll_base)
		return 0;

	l_val = readl_relaxed(c->pll_base + c->l_off) & PLL_L_VAL_MASK;
	if (!l_val)
		return parent_rate ? parent_rate : XO_RATE_HZ;

	return (unsigned long)l_val * XO_RATE_HZ;
}

static long cpu_8996_round_rate(struct clk_hw *hw, unsigned long rate,
				unsigned long *parent_rate)
{
	struct cpu_8996_clk *c = to_cpu_8996_clk(hw);
	unsigned long clamped;
	u32 l_val;

	if (!c->pll_base)
		return 0;

	clamped = clamp_t(unsigned long, rate, c->min_rate, c->max_rate);
	l_val = DIV_ROUND_CLOSEST(clamped, XO_RATE_HZ);
	if (l_val == 0)
		l_val = 1;

	return (long)((unsigned long)l_val * XO_RATE_HZ);
}

static int cpu_8996_set_rate(struct clk_hw *hw, unsigned long rate,
			     unsigned long parent_rate)
{
	struct cpu_8996_clk *c = to_cpu_8996_clk(hw);
	unsigned long flags;
	u32 l_val, mode, mux_val;
	int ret;

	if (!c->pll_base || !c->mux_base)
		return -ENODEV;

	l_val = DIV_ROUND_CLOSEST(clamp_t(unsigned long, rate,
					  c->min_rate, c->max_rate),
				  XO_RATE_HZ);
	if (!l_val || l_val > PLL_L_VAL_MASK)
		return -EINVAL;

	spin_lock_irqsave(&c->lock, flags);

	/* Switch glitch-free mux to safe auxiliary source before reprogramming */
	mux_val = readl_relaxed(c->mux_base + c->mux_off);
	writel_relaxed((mux_val & ~GFMUX_SRC_MASK) | GFMUX_SRC_AUX,
		       c->mux_base + c->mux_off);
	mb();

	/* Put PLL out of output enable, reprogram L_VAL, re-enable */
	mode = readl_relaxed(c->pll_base + c->mode_off);
	writel_relaxed(mode & ~PLL_OUTCTRL, c->pll_base + c->mode_off);
	mb();

	writel_relaxed(l_val, c->pll_base + c->l_off);
	writel_relaxed(0, c->pll_base + c->alpha_off);
	mb();

	mode |= PLL_BYPASSNL | PLL_RESET_N;
	writel_relaxed(mode, c->pll_base + c->mode_off);
	mb();

	ret = readl_poll_timeout_atomic(c->pll_base + c->mode_off, mode,
					mode & PLL_LOCK_DET, 5,
					PLL_LOCK_TIMEOUT_US);
	if (!ret) {
		writel_relaxed(mode | PLL_OUTCTRL, c->pll_base + c->mode_off);
		mb();
	}

	/* Switch mux back to primary PLL */
	mux_val = readl_relaxed(c->mux_base + c->mux_off);
	writel_relaxed((mux_val & ~GFMUX_SRC_MASK) |
		       (c->mux_pll_sel & GFMUX_SRC_MASK),
		       c->mux_base + c->mux_off);
	mb();

	spin_unlock_irqrestore(&c->lock, flags);

	return ret;
}

static const struct clk_ops cpu_8996_clk_ops = {
	.recalc_rate = cpu_8996_recalc_rate,
	.round_rate = cpu_8996_round_rate,
	.set_rate = cpu_8996_set_rate,
};

static unsigned long cpu_8996_debug_recalc_rate(struct clk_hw *hw,
						unsigned long parent_rate)
{
	return 0;
}

static const struct clk_ops cpu_8996_debug_ops = {
	.recalc_rate = cpu_8996_debug_recalc_rate,
};

static struct clk_hw *cpu_8996_of_clk_get(struct of_phandle_args *clkspec,
					  void *data)
{
	struct cpu_8996_data *d = data;
	u32 id;

	if (clkspec->args_count < 1)
		return ERR_PTR(-EINVAL);

	id = clkspec->args[0];
	switch (id) {
	case clk_pwrcl_clk:
		return &d->pwrcl.hw;
	case clk_perfcl_clk:
		return &d->perfcl.hw;
	case clk_cbf_clk:
		return &d->cbf.hw;
	case clk_cpu_debug_mux:
		return &d->debug_mux.hw;
	default:
		return ERR_PTR(-EINVAL);
	}
}

static void __iomem *cpu_8996_ioremap_byname(struct platform_device *pdev,
					     const char *name)
{
	struct resource *res;

	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, name);
	if (!res)
		return NULL;

	return devm_ioremap(&pdev->dev, res->start, resource_size(res));
}

static int cpu_8996_register_clk(struct device *dev, struct cpu_8996_clk *c,
				 const char *name,
				 const struct clk_ops *ops,
				 unsigned long flags)
{
	struct clk_init_data init = {};

	init.name = name;
	init.ops = ops;
	init.flags = flags;
	init.num_parents = 0;

	c->hw.init = &init;
	spin_lock_init(&c->lock);

	return devm_clk_hw_register(dev, &c->hw);
}

static int cpu_8996_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device_node *np = dev->of_node;
	struct cpu_8996_data *d;
	void __iomem *pwrcl_pll, *perfcl_pll, *cbf_pll;
	void __iomem *pwrcl_mux, *perfcl_mux, *cbf_mux;
	int ret;

	d = devm_kzalloc(dev, sizeof(*d), GFP_KERNEL);
	if (!d)
		return -ENOMEM;

	d->is_pro = of_device_is_compatible(np, "qcom,cpu-clock-8996-pro");
	d->is_v3 = of_device_is_compatible(np, "qcom,cpu-clock-8996-v3");

	pwrcl_pll = cpu_8996_ioremap_byname(pdev, "pwrcl_pll");
	perfcl_pll = cpu_8996_ioremap_byname(pdev, "perfcl_pll");
	cbf_pll = cpu_8996_ioremap_byname(pdev, "cbf_pll");
	pwrcl_mux = cpu_8996_ioremap_byname(pdev, "pwrcl_mux");
	perfcl_mux = cpu_8996_ioremap_byname(pdev, "perfcl_mux");
	cbf_mux = cpu_8996_ioremap_byname(pdev, "cbf_mux");

	if (!pwrcl_pll || !perfcl_pll || !cbf_pll ||
	    !pwrcl_mux || !perfcl_mux || !cbf_mux) {
		dev_err(dev, "failed to map MSM8996 CPU clock registers\n");
		return -ENOMEM;
	}

	d->pwrcl.pll_base = pwrcl_pll;
	d->pwrcl.mux_base = pwrcl_mux;
	d->pwrcl.mode_off = C_PLL_MODE;
	d->pwrcl.l_off = C_PLL_L_VAL;
	d->pwrcl.alpha_off = C_PLL_ALPHA;
	d->pwrcl.mux_off = APC_MUX_OFFSET;
	d->pwrcl.mux_pll_sel = GFMUX_SRC_PLL;
	d->pwrcl.min_rate = 307200000UL;
	d->pwrcl.max_rate = d->is_pro ? 2188800000UL : 1593600000UL;

	d->perfcl.pll_base = perfcl_pll;
	d->perfcl.mux_base = perfcl_mux;
	d->perfcl.mode_off = C_PLL_MODE;
	d->perfcl.l_off = C_PLL_L_VAL;
	d->perfcl.alpha_off = C_PLL_ALPHA;
	d->perfcl.mux_off = APC_MUX_OFFSET;
	d->perfcl.mux_pll_sel = GFMUX_SRC_PLL;
	d->perfcl.min_rate = 307200000UL;
	d->perfcl.max_rate = d->is_pro ? 2342400000UL : 2150400000UL;

	d->cbf.pll_base = cbf_pll;
	d->cbf.mux_base = cbf_mux;
	d->cbf.mode_off = CBF_PLL_MODE;
	d->cbf.l_off = CBF_PLL_L_VAL;
	d->cbf.alpha_off = CBF_PLL_ALPHA;
	d->cbf.mux_off = CBF_MUX_OFFSET;
	d->cbf.mux_pll_sel = GFMUX_SRC_PLL;
	d->cbf.min_rate = 307200000UL;
	d->cbf.max_rate = d->is_pro ? 1612800000UL : 1516800000UL;

	ret = cpu_8996_register_clk(dev, &d->pwrcl, "pwrcl_clk",
				    &cpu_8996_clk_ops,
				    CLK_GET_RATE_NOCACHE | CLK_IS_CRITICAL);
	if (ret)
		return ret;

	ret = cpu_8996_register_clk(dev, &d->perfcl, "perfcl_clk",
				    &cpu_8996_clk_ops,
				    CLK_GET_RATE_NOCACHE | CLK_IS_CRITICAL);
	if (ret)
		return ret;

	ret = cpu_8996_register_clk(dev, &d->cbf, "cbf_clk",
				    &cpu_8996_clk_ops,
				    CLK_GET_RATE_NOCACHE | CLK_IS_CRITICAL);
	if (ret)
		return ret;

	ret = cpu_8996_register_clk(dev, &d->debug_mux, "cpu_debug_mux",
				    &cpu_8996_debug_ops, 0);
	if (ret)
		return ret;

	ret = devm_of_clk_add_hw_provider(dev, cpu_8996_of_clk_get, d);
	if (ret) {
		dev_err(dev, "failed to register CPU clock OF provider: %d\n",
			ret);
		return ret;
	}

	platform_set_drvdata(pdev, d);
	dev_info(dev, "MSM8996%s CPU/CBF CCF clocks registered (pwrcl=%luHz perfcl=%luHz cbf=%luHz)\n",
		 d->is_pro ? "Pro" : (d->is_v3 ? "v3" : ""),
		 clk_hw_get_rate(&d->pwrcl.hw),
		 clk_hw_get_rate(&d->perfcl.hw),
		 clk_hw_get_rate(&d->cbf.hw));

	return 0;
}

static const struct of_device_id cpu_8996_match_table[] = {
	{ .compatible = "qcom,cpu-clock-8996" },
	{ .compatible = "qcom,cpu-clock-8996-v2" },
	{ .compatible = "qcom,cpu-clock-8996-v3" },
	{ .compatible = "qcom,cpu-clock-8996-pro" },
	{ }
};
MODULE_DEVICE_TABLE(of, cpu_8996_match_table);

static struct platform_driver cpu_8996_driver = {
	.probe = cpu_8996_probe,
	.driver = {
		.name = "qcom-cpu-clock-8996",
		.of_match_table = cpu_8996_match_table,
	},
};

static int __init cpu_8996_init(void)
{
	return platform_driver_register(&cpu_8996_driver);
}
arch_initcall(cpu_8996_init);

MODULE_DESCRIPTION("Qualcomm MSM8996 Kryo CPU/CBF CCF Clock Driver");
MODULE_LICENSE("GPL v2");
