#!/bin/bash
#
# Stock kernel for LG Electronics msm8996 devices build script by jcadduono
# -(heavily)modified by stendro
# -(FIXED config merging + olddefconfig by xc112lg)
#
############################# BEFORE STARTING #############################
#
# download a working toolchain and extract it somewhere and configure this
# file to point to the toolchain's root directory.
#
# once you've set up the config section how you like it, you can simply run
# ./build.sh [VARIANT]
#
################################ VARIANTS ################################
#
# H850		= International (Global)
#		LGH850   (LG G5)
#
# H830		= T-Mobile (US)
#		LGH830   (LG G5)
#
# RS988		= Unlocked (US)
#		LGRS988  (LG G5)
#
#   *************************
#
# H910		= AT&T (US)
#		LGH910   (LG V20)
#
# H915		= Canada (CA)
#		LGH915   (LG V20)
#
# H918		= T-Mobile (US)
#		LGH918   (LG V20)
#
# US996		= US Cellular & Unlocked (US)
#		LGUS996  (LG V20)
#
# US996D	= US Cellular & Unlocked (US)
#		LGUS996  (LG V20) (Unlocked with Engineering Bootloader)
#
# VS995		= Verizon (US)
#		LGVS995  (LG V20)
#
# H990DS	= International (Global)
#		LGH990   (LG V20)
#
# H990TR	= Turkey (TR)
#		LGH990   (LG V20)
#
# LS997		= Sprint (US)
#		LGLS997  (LG V20)
#
# F800K/L/S	= Korea (KR)
#		LGF800   (LG V20)
#
#   *************************
#
# H870		= International (Global)
#		LGH870   (LG G6)
#
# US997		= US Cellular & Unlocked (US)
#		US997    (LG G6)
#
# H872		= T-Mobile (US)
#		LGH872   (LG G6)
#
################################# CONFIG #################################

# Assume build_all is not being used, will be automatically changed if it is
SINGLEBUILD="yes"

# root directory of this kernel (this script's location)
RDIR=$(pwd)

# build dir
BDIR=build

# version file
VFIL=VERSION

# expand version
VER=$(cat $RDIR/$VFIL)

# ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
# ------------------------- BUILD CONFIG OPTIONS -------------------------
#
# "user"@"host"
KBUSER=stendro_+_AShiningRay_+_continued_by_xc112lg
KBHOST=crave.io

# ccache: yes or no
USE_CCACHE=yes

# select cpu threads
THREADS=$(grep -c "processor" /proc/cpuinfo)

# root directory where toolchains are downloaded/extracted to
TOOLCHAINS_DIR=/workspaces/toolchains

# Neutron Clang lives here; installed automatically via AntMan if missing
CLANG_DIR=$TOOLCHAINS_DIR/neutron-clang

# GNU binutils/CROSS_COMPILE triples used alongside clang (for the 32-bit
# CONFIG_COMPAT_VDSO build and as a fallback if the integrated assembler
# can't handle something). These are expected to already exist; adjust the
# paths below if you keep them somewhere else.
GCC64_DIR=$TOOLCHAINS_DIR/aarch64-elf
GCC32_DIR=$TOOLCHAINS_DIR/arm-eabi

# AntMan source and the marker that records the one-time glibc patch
ANTMAN_URL="https://raw.githubusercontent.com/Neutron-Toolchains/antman/main/antman"
GLIBC_MARKER="$CLANG_DIR/.glibc_patched"

# -------------------------------- END -----------------------------------
# ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
#
# color codes
COLOR_N="\033[0m"
COLOR_R="\033[0;31m"
COLOR_G="\033[1;32m"
COLOR_Y="\033[1;33m"
COLOR_P="\033[1;35m"

ABORT() {
	echo -e $COLOR_R"Error: $*"$COLOR_N
	exit 1
}

# downloads antman as a real file so it can be re-run for patching
DOWNLOAD_ANTMAN() {
	curl -fsSL -o antman "$ANTMAN_URL" || ABORT "Failed to download AntMan!"
	chmod +x antman
}

# installs Neutron Clang via AntMan if missing, then patches glibc once
SETUP_TOOLCHAINS() {
	if [ ! -d "$CLANG_DIR/bin" ]; then
		echo -e $COLOR_G"Neutron Clang not found! Installing using AntMan..."$COLOR_N
		mkdir -p "$CLANG_DIR" || ABORT "Failed to create $CLANG_DIR"

		(
			cd "$CLANG_DIR" || exit 1
			DOWNLOAD_ANTMAN
			./antman -S
		) || ABORT "AntMan installation failed!"

		[ -x "$CLANG_DIR/bin/clang" ] \
			|| ABORT "Neutron Clang install verification failed at $CLANG_DIR/bin/clang"
	fi

	# host glibc is older than the toolchain requires, so patch once
	if [ ! -f "$GLIBC_MARKER" ]; then
		echo -e $COLOR_G"Patching toolchain for host glibc..."$COLOR_N

		(
			cd "$CLANG_DIR" || exit 1
			[ -f antman ] || DOWNLOAD_ANTMAN
			./antman --patch=glibc
		) || ABORT "glibc patch failed!"

		touch "$GLIBC_MARKER"
	fi
}

# installs ccache via the system package manager if it isn't already available
INSTALL_CCACHE() {
	echo -e $COLOR_G"ccache not found, installing..."$COLOR_N

	if command -v apt-get >/dev/null 2>&1; then
		if [ "$(id -u)" = "0" ]; then
			apt-get update; apt-get install -y ccache
		else
			sudo apt-get update; sudo apt-get install -y ccache bc
		fi
	elif command -v dnf >/dev/null 2>&1; then
		if [ "$(id -u)" = "0" ]; then
			dnf install -y ccache
		else
			sudo dnf install -y ccache
		fi
	elif command -v pacman >/dev/null 2>&1; then
		if [ "$(id -u)" = "0" ]; then
			pacman -Sy --noconfirm ccache
		else
			sudo pacman -Sy --noconfirm ccache
		fi
	else
		ABORT "Could not find a supported package manager to install ccache. Please install it manually."
	fi

	command -v ccache >/dev/null 2>&1 \
		|| ABORT "ccache installation failed. Please install it manually."
}

# fetch (or reuse cached) toolchain before we try to query the compiler version
SETUP_TOOLCHAINS

# make sure neutron clang wins the PATH lookup over any system/gcc toolchain
export PATH="$CLANG_DIR/bin:$GCC64_DIR/bin:$GCC32_DIR/bin:$PATH"

# compiler version
GCC_VER="$("$CLANG_DIR/bin/clang" --version | head -n1)"

# ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
# --------------------------- RIGID PORTION ------------------------------
#

export ARCH=arm64
export SUBARCH=arm64
export KBUILD_BUILD_USER=$KBUSER
export KBUILD_BUILD_HOST=$KBHOST
export LOCALVERSION="-${VER}"
export CROSS_COMPILE="aarch64-linux-gnu-"
export CROSS_COMPILE_ARM32="arm-linux-gnueabi-"
export CLANG_TRIPLE="aarch64-linux-gnu-"
export LLVM=1
export LLVM_IAS=1
if [ "$USE_CCACHE" = "yes" ]; then
  export CCACHE_DIR="/workspaces/ccache"
  mkdir -p "$CCACHE_DIR" || ABORT "Failed to create $CCACHE_DIR"
  MAKE_CC="ccache clang"
else
  MAKE_CC="clang"
fi

# extra LLVM tool overrides, passed to every make invocation below
LLVM_MAKE_ARGS=(
	LD="ld.lld"
	AR="llvm-ar"
	NM="llvm-nm"
	STRIP="llvm-strip"
	OBJCOPY="llvm-objcopy"
	OBJDUMP="llvm-objdump"
	READELF="llvm-readelf"
	HOSTCC="clang"
	HOSTCXX="clang++"
	HOSTAR="llvm-ar"
	HOSTLD="ld.lld"
	LLVM=1
	LLVM_IAS=1
	CFLAGS="-Wno-unused-but-set-variable"
)

# In case a model isn't passed as an argument, this block acts as a fallback
MODEL_ARRAY=("H850" "H830" "RS988" "H870" "H870d" "US997" "H872" "H910" "H918" "H990" "LS997" "US996" "US996D" "VS995")
FALLBACK_GET_VARIANT() {
	if [[ ${SELECTED_MODEL} = "" ]]; then
		echo -e "List of available variants:"
		echo -e "G5  -> [$COLOR_G H850, H830, RS988 $COLOR_N]"
		echo -e "G6  -> [$COLOR_G H870, H870d, US997, H872 $COLOR_N]"
		echo -e "V20 -> [$COLOR_G H910, H918, H990, LS997, US996, US996D (Dirtysanta), VS995 $COLOR_N]"
		read -p "Please select your model: " DEVICE
	fi

	# This checks if the user's model is supported by the kernel.
	if [[ " ${MODEL_ARRAY[*]} " != *" ${DEVICE} "* ]];	then
		echo -e "${COLOR_R}Your model wasn't found. Please check for errors (such as lower-case).${COLOR_N} \n"
		FALLBACK_GET_VARIANT
	fi
}

# selected device
[ "$1" ] && DEVICE=$1
[ "$DEVICE" ] || FALLBACK_GET_VARIANT

# Checks if the build_all script isn't being used
if [ "$2" = "build_all" ]; then
    SINGLEBUILD="no"
else
    SINGLEBUILD="yes"
fi

# link device name to lg config files
COMMON_DEFCONFIG=vendor/lge/lge_msm8996_defconfig

if [ "$DEVICE" = "H850" ]; then
  DEVICE_DEFCONFIG=vendor/lge/h850.config
  BOARD_DEFCONFIG=vendor/lge/lge_alice_common.config
elif [ "$DEVICE" = "H830" ]; then
  DEVICE_DEFCONFIG=vendor/lge/h830.config
  BOARD_DEFCONFIG=vendor/lge/lge_alice_common.config
elif [ "$DEVICE" = "RS988" ]; then
  DEVICE_DEFCONFIG=vendor/lge/rs988.config
  BOARD_DEFCONFIG=vendor/lge/lge_alice_common.config
elif [ "$DEVICE" = "H870" ]; then
  DEVICE_DEFCONFIG=vendor/lge/h870.config
  BOARD_DEFCONFIG=vendor/lge/lge_lucye_common.config
elif [ "$DEVICE" = "H870d" ]; then
  DEVICE_DEFCONFIG=vendor/lge/h870d.config
  BOARD_DEFCONFIG=vendor/lge/lge_lucye_common.config
elif [ "$DEVICE" = "H872" ]; then
  DEVICE_DEFCONFIG=vendor/lge/h872.config
  BOARD_DEFCONFIG=vendor/lge/lge_lucye_common.config
elif [ "$DEVICE" = "US997" ]; then
  DEVICE_DEFCONFIG=vendor/lge/us997.config
  BOARD_DEFCONFIG=vendor/lge/lge_lucye_common.config
elif [ "$DEVICE" = "H918" ]; then
  DEVICE_DEFCONFIG=vendor/lge/h918.config
  BOARD_DEFCONFIG=vendor/lge/lge_elsa_common.config
elif [ "$DEVICE" = "H910" ]; then
  DEVICE_DEFCONFIG=vendor/lge/h910.config
  BOARD_DEFCONFIG=vendor/lge/lge_elsa_common.config
elif [ "$DEVICE" = "H990" ]; then
  DEVICE_DEFCONFIG=vendor/lge/h990.config
  BOARD_DEFCONFIG=vendor/lge/lge_elsa_common.config
elif [ "$DEVICE" = "US996" ]; then
  DEVICE_DEFCONFIG=vendor/lge/us996.config
  BOARD_DEFCONFIG=vendor/lge/lge_elsa_common.config
elif [ "$DEVICE" = "US996D" ]; then
  DEVICE_DEFCONFIG=vendor/lge/us996d.config
  BOARD_DEFCONFIG=vendor/lge/lge_elsa_common.config
elif [ "$DEVICE" = "VS995" ]; then
  DEVICE_DEFCONFIG=vendor/lge/vs995.config
  BOARD_DEFCONFIG=vendor/lge/lge_elsa_common.config
elif [ "$DEVICE" = "LS997" ]; then
  DEVICE_DEFCONFIG=vendor/lge/ls997.config
  BOARD_DEFCONFIG=vendor/lge/lge_elsa_common.config
else
  ABORT "Invalid device '${DEVICE}' specified! Make sure to use upper-case."
fi

SWAN2000_DEFCONFIG=vendor/lge/swan2000.config

# check for stuff
[ -f "$RDIR/arch/$ARCH/configs/${COMMON_DEFCONFIG}" ] \
	|| ABORT "$COMMON_DEFCONFIG not found in $ARCH configs!"

[ -f "$RDIR/arch/$ARCH/configs/${BOARD_DEFCONFIG}" ] \
	|| ABORT "$BOARD_DEFCONFIG not found in $ARCH configs!"

[ -f "$RDIR/arch/$ARCH/configs/${DEVICE_DEFCONFIG}" ] \
	|| ABORT "$DEVICE_DEFCONFIG not found in $ARCH configs!"

[ -x "$CLANG_DIR/bin/clang" ] \
	|| ABORT "Neutron Clang not found at: $CLANG_DIR/bin/clang"

[ -x "$GCC32_DIR/bin/arm-linux-gnueabi-gcc" ] \
	|| echo -e $COLOR_R"32-bit GNU toolchain not found at $GCC32_DIR, required for COMPAT_VDSO (VDSO32)."$COLOR_N

if [ "$USE_CCACHE" = "yes" ]; then
	command -v ccache >/dev/null 2>&1 || INSTALL_CCACHE
fi

if [ -f "$BDIR/DEVICE" ] && \
	[ "$(cat $BDIR/DEVICE)" = "$DEVICE" ]; then
	ASK_CLEAN=yes
fi

# build commands
CLEAN_BUILD() {
	echo -e $COLOR_G"Cleaning build folder..."$COLOR_N
	rm -rf $BDIR && sleep 5
}

SETUP_BUILD() {
	echo -e $COLOR_G"Creating kernel config..."$COLOR_N
	mkdir -p $BDIR
	echo "$DEVICE" > $BDIR/DEVICE \
		|| echo -e $COLOR_R"Failed to reflect device!"$COLOR_N
	
	# Use proper config merging with merge_config.sh
	echo -e $COLOR_G"Merging kernel configs..."$COLOR_N
	
	# Prepare config file list for merging (use full paths)
	CONFIGS_TO_MERGE="$RDIR/arch/$ARCH/configs/$COMMON_DEFCONFIG"
	CONFIGS_TO_MERGE="$CONFIGS_TO_MERGE $RDIR/arch/$ARCH/configs/$BOARD_DEFCONFIG"
	CONFIGS_TO_MERGE="$CONFIGS_TO_MERGE $RDIR/arch/$ARCH/configs/$DEVICE_DEFCONFIG"
	CONFIGS_TO_MERGE="$CONFIGS_TO_MERGE $RDIR/arch/$ARCH/configs/$SWAN2000_DEFCONFIG"
	
	if [ $SINGLEBUILD = "yes" ]; then
	    # Use merge_config.sh to properly combine all configs
	    bash $RDIR/scripts/kconfig/merge_config.sh -O $BDIR -m $CONFIGS_TO_MERGE \
		    || ABORT "Failed to merge kernel configs."
	    
	    # Use olddefconfig to apply defaults for NEW options (non-interactive)
	    echo -e $COLOR_G"Applying kernel config defaults..."$COLOR_N
	    make -C "$RDIR" O=$BDIR CROSS_COMPILE=$CROSS_COMPILE CROSS_COMPILE_ARM32=$CROSS_COMPILE_ARM32 CC="$MAKE_CC" "${LLVM_MAKE_ARGS[@]}" olddefconfig \
		    || ABORT "Failed to apply kernel config defaults."
	else
	    # build_all will send config logs to a file
	    bash $RDIR/scripts/kconfig/merge_config.sh -O $BDIR -m $CONFIGS_TO_MERGE &> zBuild_all.log \
		    || ABORT "Failed to merge kernel configs."
	    
	    make -C "$RDIR" O=$BDIR CROSS_COMPILE=$CROSS_COMPILE CROSS_COMPILE_ARM32=$CROSS_COMPILE_ARM32 CC="$MAKE_CC" "${LLVM_MAKE_ARGS[@]}" olddefconfig &> zBuild_all.log \
		    || ABORT "Failed to apply kernel config defaults."
	fi
}

BUILD_KERNEL() {
	echo -e $COLOR_G"Compiling kernel for ${DEVICE}..."$COLOR_N
	TIMESTAMP1=$(date +%s)
	
	if [ $SINGLEBUILD = "yes" ]; then
	    while ! make -C "$RDIR" O=$BDIR CROSS_COMPILE=$CROSS_COMPILE CROSS_COMPILE_ARM32=$CROSS_COMPILE_ARM32 CC="$MAKE_CC" "${LLVM_MAKE_ARGS[@]}" -j"$THREADS"; do
		    read -rp "Build failed. Retry? " do_retry
		    case $do_retry in
			    Y|y) continue ;;
			    *) ABORT "Compilation aborted." ;;
		    esac
	    done
	else
	    # build_all will send compile logs to a file
	    while ! make -C "$RDIR" O=$BDIR CROSS_COMPILE=$CROSS_COMPILE CROSS_COMPILE_ARM32=$CROSS_COMPILE_ARM32 CC="$MAKE_CC" "${LLVM_MAKE_ARGS[@]}" -j"$THREADS" &> zBuild_all.log; do
		    read -rp "Build failed. Retry? " do_retry
		    case $do_retry in
			    Y|y) continue ;;
			    *) ABORT "Compilation aborted." ;;
		    esac
	    done
	fi
	
	TIMESTAMP2=$(date +%s)
	BSEC=$((TIMESTAMP2-TIMESTAMP1))
	BTIME=$(printf '%02dm:%02ds' $(($BSEC/60)) $(($BSEC%60)))
}

INSTALL_MODULES() {
	grep -q 'CONFIG_MODULES=y' $BDIR/.config || return 0
	echo -e $COLOR_G"Installing kernel modules..."$COLOR_N
	
	if [ $SINGLEBUILD = "yes" ]; then
	    make -C "$RDIR" O=$BDIR CROSS_COMPILE=$CROSS_COMPILE CROSS_COMPILE_ARM32=$CROSS_COMPILE_ARM32 CC="$MAKE_CC" "${LLVM_MAKE_ARGS[@]}" \
	        INSTALL_MOD_PATH="." \
	        INSTALL_MOD_STRIP=1 \
	        modules_install
	else
	    # build_all will send module logs to a file
	    make -C "$RDIR" O=$BDIR CROSS_COMPILE=$CROSS_COMPILE CROSS_COMPILE_ARM32=$CROSS_COMPILE_ARM32 CC="$MAKE_CC" "${LLVM_MAKE_ARGS[@]}" \
	        INSTALL_MOD_PATH="." \
	        INSTALL_MOD_STRIP=1 \
	        modules_install &> zBuild_all.log
	fi
	
	rm -f $BDIR/lib/modules/*/build $BDIR/lib/modules/*/source
}

PREPARE_NEXT() {
	if grep -q 'CONFIG_KERNEL_LZ4=y' $BDIR/.config; then
	  echo lz4 > $BDIR/COMPRESSION \
		|| echo -e $COLOR_R"Failed to reflect compression method!"$COLOR_N
	else
	  echo gz > $BDIR/COMPRESSION \
		|| echo -e $COLOR_R"Failed to reflect compression method!"$COLOR_N
	fi
	git log --oneline -50 > $BDIR/GITCOMMITS \
		|| echo -e $COLOR_R"Failed to reflect commit log!"$COLOR_N
}

cd "$RDIR" || ABORT "Failed to enter $RDIR!"
echo -e $COLOR_G"Building ${DEVICE} ${VER}..."$COLOR_N
echo -e $COLOR_P"Using $GCC_VER..."$COLOR_N

if [ "$USE_CCACHE" = "yes" ]; then
  echo -e $COLOR_P"Using CCACHE..."$COLOR_N
fi

# ask before cleaning if device
# is the same as previous build
if [ $SINGLEBUILD = "yes" ]; then
    if [ "$ASK_CLEAN" = "yes" ]; then
      while true; do
        echo -e $COLOR_Y
        read -p "Same device as the last build. Do you wish to clean the build directory? (y/n) " yn
        echo -e $COLOR_N
        case $yn in
          [Yy]* ) CLEAN_BUILD && break ;;
          [Nn]* ) break ;;
          * ) echo -e $COLOR_R"Please answer 'y' or 'n'"$COLOR_N ;;
        esac
      done
    else
      CLEAN_BUILD
    fi
else
    # Always clean build folder for next build on build_all
    CLEAN_BUILD
fi

SETUP_BUILD
BUILD_KERNEL
INSTALL_MODULES
PREPARE_NEXT

echo -e $COLOR_G"Finished building ${DEVICE} ${VER} -- Kernel compilation took $COLOR_R$BTIME$COLOR_N"

if [ $SINGLEBUILD = "yes" ]; then
    echo -e $COLOR_P"Run './copy_finished.sh' to create the flashable AnyKernel zip."$COLOR_N
	./copy_finished.sh
	# Removed: the remote "curl ... | bash" line. It ran unreviewed code from a
	# GitHub repo on every build. Re-add it only with a pinned commit hash, e.g.:
	# curl -sf https://raw.githubusercontent.com/xc112lg/evolutiion_lgg6/<commit-sha>/upkernel.sh | bash
fi