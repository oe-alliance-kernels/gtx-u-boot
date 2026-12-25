/*
 * (C) Copyright 2013
 * David Feng <fenghua@phytium.com.cn>
 *
 * SPDX-License-Identifier:	GPL-2.0+
 */

#include <asm-offsets.h>
#include <config.h>
#include <version.h>
#include <linux/linkage.h>
#include <asm/macro.h>
#include <asm/armv8/mmu.h>
#include <asm/system.h>

/*************************************************************************
 *
 * Startup Code (reset vector)
 *
 *************************************************************************/

.globl	_start
_start:
	b	reset

	.align 3

.globl	_TEXT_BASE
_TEXT_BASE:
	.quad	CONFIG_SYS_TEXT_BASE

/*
 * These are defined in the linker script.
 */
.globl	_end_ofs
_end_ofs:
	.quad	_end - _start

.globl	_bss_start_ofs
_bss_start_ofs:
	.quad	__bss_start - _start

.globl	_bss_end_ofs
_bss_end_ofs:
	.quad	__bss_end - _start

reset:
	/*
	 * The GTX Combo factory boot loader calls this one through "go", with
	 * its MMU and caches on. Keep its state for gtx_chain_return and write
	 * its cached data to memory before anything invalidates the cache.
	 */
	adrp	x9, gtx_chain_ctx
	add	x9, x9, :lo12:gtx_chain_ctx
	stp	x18, x19, [x9, #0]
	stp	x20, x21, [x9, #16]
	stp	x22, x23, [x9, #32]
	stp	x24, x25, [x9, #48]
	stp	x26, x27, [x9, #64]
	stp	x28, x29, [x9, #80]
	mov	x10, sp
	stp	x30, x10, [x9, #96]
	mrs	x10, daif
	mrs	x11, CurrentEL
	lsr	x11, x11, #2
	stp	x10, x11, [x9, #112]
	cmp	x11, #2
	b.ne	91f
	mrs	x10, sctlr_el2
	mrs	x11, ttbr0_el2
	stp	x10, x11, [x9, #128]
	mrs	x10, tcr_el2
	mrs	x11, mair_el2
	stp	x10, x11, [x9, #144]
	mrs	x10, vbar_el2
	str	x10, [x9, #160]
	b	92f
91:	cmp	x11, #1
	b.ne	92f
	mrs	x10, sctlr_el1
	mrs	x11, ttbr0_el1
	stp	x10, x11, [x9, #128]
	mrs	x10, tcr_el1
	mrs	x11, mair_el1
	stp	x10, x11, [x9, #144]
	mrs	x10, vbar_el1
	str	x10, [x9, #160]
92:	bl	__asm_flush_dcache_all

	/*
	 * Could be EL3/EL2/EL1, Initial State:
	 * Little Endian, MMU Disabled, i/dCache Disabled
	 */
	adr	x0, vectors
	switch_el x1, 3f, 2f, 1f
3:	msr	vbar_el3, x0
	mrs	x0, scr_el3
	orr	x0, x0, #0xf			/* SCR_EL3.NS|IRQ|FIQ|EA */
	msr	scr_el3, x0
	msr	cptr_el3, xzr			/* Enable FP/SIMD */
	ldr	x0, =COUNTER_FREQUENCY
	msr	cntfrq_el0, x0			/* Initialize CNTFRQ */
	b	0f
2:	msr	vbar_el2, x0
	mov	x0, #0x33ff
	msr	cptr_el2, x0			/* Enable FP/SIMD */
	b	0f
1:	msr	vbar_el1, x0
	mov	x0, #3 << 20
	msr	cpacr_el1, x0			/* Enable FP/SIMD */
0:

	/*
	 * Cache/BPB/TLB Invalidate
	 * i-cache is invalidated before enabled in icache_enable()
	 * tlb is invalidated before mmu is enabled in dcache_enable()
	 * d-cache is invalidated before enabled in dcache_enable()
	 */

	/* Processor specific initialization */
	bl	lowlevel_init

	branch_if_master x0, x1, master_cpu

	/*
	 * Slave CPUs
	 */
#ifdef CONFIG_CMD_AML_MTEST
.extern get_gd_addr
.extern get_stack_base
.extern enable_caches
.extern get_core_entry_fn
.extern mmu_setup
#endif
slave_cpu:
#ifdef CONFIG_CMD_AML_MTEST
	bl get_gd_addr
	mov x18, x0

	mrs x0, mpidr_el1
	ubfx x1, x0, #24, 1
	cbz x1, slave_cpu_next
	lsr x0, x0, #8
slave_cpu_next:
	and	x1, x0, #0xff
	and	x0, x0, #0xff00
	add	x0, x1, x0, LSR #6

	bl get_stack_base
	mov sp, x0

	//bl enable_caches
	bl __asm_invalidate_icache_all
	switch_el x1, i3f, i2f, i1f
i3f:
	mrs x0, sctlr_el3
	orr x0, x0, #CR_I
	msr sctlr_el3, x0
	isb
	b i0f
i2f:
	mrs x0, sctlr_el2
	orr x0, x0, #CR_I
	msr sctlr_el2, x0
	isb
	b i0f
i1f:
	mrs x0, sctlr_el1
	orr x0, x0, #CR_I
	msr sctlr_el1, x0
	isb
i0f:

	bl __asm_invalidate_dcache_all
	bl __asm_invalidate_tlb_all
	bl mmu_setup
	switch_el x1, d3f, d2f, d1f
d3f:
	mrs x0, sctlr_el3
	orr x0, x0, #CR_C
	msr sctlr_el3, x0
	isb
	b d0f
d2f:
	mrs x0, sctlr_el2
	orr x0, x0, CR_C
	msr sctlr_el2, x0
	isb
	b d0f
d1f:
	mrs x0, sctlr_el1
	orr x0, x0, CR_C
	msr sctlr_el1, x0
	isb
d0f:

	mrs x0, mpidr_el1
	ubfx x1, x0, #24, 1
	cbz x1, slave_cpu_next1
	lsr x0, x0, #8
slave_cpu_next1:
	and	x1, x0, #0xff
	and	x0, x0, #0xff00
	add	x0, x1, x0, LSR #6
	bl get_core_entry_fn
	mov x2, x0
	mrs x0, mpidr_el1
	ubfx x1, x0, #24, 1
	cbz x1, slave_cpu_next2
	lsr x0, x0, #8
slave_cpu_next2:
	and	x1, x0, #0xff
	and	x0, x0, #0xff00
	add	x0, x1, x0, LSR #6
	br x2

	b .
#endif
	wfe
	ldr	x1, =CPU_RELEASE_ADDR
	ldr	x0, [x1]
	cbz	x0, slave_cpu
	br	x0			/* branch to the given address */

	/*
	 * Master CPU
	 */
master_cpu:
	bl	_main

/*-----------------------------------------------------------------------*/

WEAK(lowlevel_init)
	mov	x29, lr			/* Save LR */

#if defined(CONFIG_GICV2) || defined(CONFIG_GICV3)
	branch_if_slave x0, 1f
	ldr	x0, =GICD_BASE
	bl	gic_init_secure
1:
#if defined(CONFIG_GICV3)
	ldr	x0, =GICR_BASE
	bl	gic_init_secure_percpu
#elif defined(CONFIG_GICV2)
	ldr	x0, =GICD_BASE
	ldr	x1, =GICC_BASE
	bl	gic_init_secure_percpu
#endif
#endif

	branch_if_master x0, x1, 2f

	/*
	 * Slave should wait for master clearing spin table.
	 * This sync prevent salves observing incorrect
	 * value of spin table and jumping to wrong place.
	 */
#if defined(CONFIG_GICV2) || defined(CONFIG_GICV3)
#ifdef CONFIG_GICV2
	ldr	x0, =GICC_BASE
#endif
	bl	gic_wait_for_interrupt
#endif

	/*
	 * All slaves will enter EL2 and optionally EL1.
	 */
	bl	armv8_switch_to_el2
#ifdef CONFIG_ARMV8_SWITCH_TO_EL1
	bl	armv8_switch_to_el1
#endif

2:
	mov	lr, x29			/* Restore LR */
	ret
ENDPROC(lowlevel_init)

WEAK(smp_kick_all_cpus)
	/* Kick secondary cpus up by SGI 0 interrupt */
	mov	x29, lr			/* Save LR */
#if defined(CONFIG_GICV2) || defined(CONFIG_GICV3)
	ldr	x0, =GICD_BASE
	bl	gic_kick_secondary_cpus
#endif
	mov	lr, x29			/* Restore LR */
	ret
ENDPROC(smp_kick_all_cpus)

/*-----------------------------------------------------------------------*/

ENTRY(c_runtime_cpu_setup)
	/* Relocate vBAR */
	adr	x0, vectors
	switch_el x1, 3f, 2f, 1f
3:	msr	vbar_el3, x0
	b	0f
2:	msr	vbar_el2, x0
	b	0f
1:	msr	vbar_el1, x0
0:

	ret
ENDPROC(c_runtime_cpu_setup)

/*
 * Give control back to the factory boot loader as if "go" returned 0. The
 * caller has stopped the devices and turned this one's MMU and caches off.
 */
ENTRY(gtx_chain_return)
	bl	__asm_invalidate_dcache_all
	bl	__asm_invalidate_icache_all
	bl	__asm_invalidate_tlb_all
	adrp	x9, gtx_chain_ctx
	add	x9, x9, :lo12:gtx_chain_ctx
	ldr	x11, [x9, #120]
	cmp	x11, #2
	b.ne	93f
	ldp	x10, x11, [x9, #144]
	msr	tcr_el2, x10
	msr	mair_el2, x11
	ldr	x10, [x9, #136]
	msr	ttbr0_el2, x10
	isb
	tlbi	alle2
	dsb	sy
	isb
	ldr	x10, [x9, #160]
	msr	vbar_el2, x10
	ldr	x10, [x9, #128]
	msr	sctlr_el2, x10
	isb
	b	94f
93:	cmp	x11, #1
	b.ne	95f
	ldp	x10, x11, [x9, #144]
	msr	tcr_el1, x10
	msr	mair_el1, x11
	ldr	x10, [x9, #136]
	msr	ttbr0_el1, x10
	isb
	tlbi	vmalle1
	dsb	sy
	isb
	ldr	x10, [x9, #160]
	msr	vbar_el1, x10
	ldr	x10, [x9, #128]
	msr	sctlr_el1, x10
	isb
94:	ic	iallu
	dsb	sy
	isb
	ldr	x10, [x9, #112]
	msr	daif, x10
	ldp	x18, x19, [x9, #0]
	ldp	x20, x21, [x9, #16]
	ldp	x22, x23, [x9, #32]
	ldp	x24, x25, [x9, #48]
	ldp	x26, x27, [x9, #64]
	ldp	x28, x29, [x9, #80]
	ldp	x30, x10, [x9, #96]
	mov	sp, x10
	mov	x0, #0
	ret
95:	b	95b
ENDPROC(gtx_chain_return)

	.pushsection .data
	.align	3
	.globl	gtx_chain_ctx
gtx_chain_ctx:
	.fill	21, 8, 0
	.popsection
