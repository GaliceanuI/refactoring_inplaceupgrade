#!/bin/bash

# This script is used to control the disk split action on HP ProLiant servers.
# It is using commands provided by Linux-GDC-OPS (Pooja Singh) and from split disk script developed by Rajanikant Sahoo.

# Exit Codes:
# ==========
# exit 1 = Error in Execution
# exit 2 = Mising prerequisites
#
# Revision History:
# ================
# Version  Date         By                 Description
# -------+------------+------------------+-------------------------------------
#  v1.0    17/08/2020   Bogdan Dumitrescu  Initial Creation
#******************************************************************************

set -u
# set -x

declare -r FULLNAME="$(readlink -e "$0")"
declare -r BASENAME="${FULLNAME##*/}"
DMIDECODE=''
PROD_NAME=''
PROD_GEN=''
HPCMD=''
os_disk_status=''
SLOT=''
ARRAY=''
LD=''
RAID=''
ARG1="${1:-}"
typeset -a LD_ARRAY=()

function menu {
	cat<<EOF

!!WARNING!! 
This script was developed by PULS Automation team to be used during PULS Patching activities.
Any usage outside of it's scope is not supported.

Usage: 
$BASENAME status             prints the current OS disk status
$BASENAME split              splits OS disk mirror into primary and backup arrays
                             This task splits an array that consists of one or more RAID 1, logical drives 
                             and then creates two arrays: a primary array and a backup array.
                             The primary array continues to be fully accessible to the operating system while
                             the backup array is hidden from the operating system
$BASENAME remirror           Re-mirror the OS array and preserve the existing data. Discard the backup array.
                             This option re-creates the original mirrored array with the current contents of 
                             the primary array.
$BASENAME activatebackup     This option makes the OS backup array fully accessible to the operating system. 
                             ACU removes the designation "backup" from the name of the array.
$BASENAME {-h|help}          prints this help

Note: Rollback feature was not implemented because it cannot be used on the OS disk in the live environment.
<< Re-mirror the array and roll back to the contents of the backup array. Discard existing data.
This option re-creates the mirrored array but restores its original contents, which are in the backup array. 
HP recommends that you do not perform this option under the following circumstances:
	- In an online environment
	- If the logical drive to be rolled back is mounted
	- If the logical drive to be rolled back is in use by the operating system >>
EOF
}

function validate_fields {
	# testing the slot number
	case "$SLOT" in
	([0-9]|[0-9][0-9]) :
    	;;
	(*)
		echo '[ERROR] Slot Name validation failed. Number expected!' && exit 2
	    ;;
	esac
	# testing the array name
	case "$ARRAY" in
	([A-Z]) :
    	;;
	(*)
		echo '[ERROR] Array Name validation failed. Letter expected!' && exit 2
	    ;;
	esac
	# testing the logical disk number
	case "$LD" in
	([0-9]|[0-9][0-9]) :
    	;;
	(*)
		echo '[ERROR] Logical Drive validation failed. Number expected!' && exit 2
	    ;;
	esac
	# testing RAID type
	case "$RAID" in
	(0|1|5|1+0) :
    	;;
	(*)
		echo '[ERROR] RAID type validation failed. 0,1,5,1+0 expected!' && exit 2
	    ;;
	esac
}

# evaluationg help or invalid arguments
case "$ARG1" in 
(-h|help)
	menu && exit 0
	;;
(status|split|remirror|activatebackup) : # accepted case to continue
	;;
(*)	
	echo 'Invalid arguments provided!' >&2 && menu && exit 1
	;;
esac

# identifying
DMIDECODE="$(which dmidecode)"
[ -z "$DMIDECODE" ] && DMIDECODE='/usr/sbin/dmidecode'
[ ! -x "$DMIDECODE" ] && echo 'dmidecode binary could not be found!' >&2 && exit 2

PROD_NAME="$("$DMIDECODE" -t 1 | grep -i 'Product Name' | awk -F': '  '{print $NF}')"

# HP Proliant server
if echo "$PROD_NAME" | grep -q ProLiant; then
	HPCMD="$(which ssacli 2>/dev/null)"
	[ -z "$HPCMD" ] && HPCMD='/usr/sbin/ssacli'
	if [ ! -x "$HPCMD" ]; then
		HPCMD="$(which hpssacli 2>/dev/null)"
		[ -z "$HPCMD" ] && HPCMD='/usr/sbin/hpssacli'
		if [ ! -x "$HPCMD" ]; then
			HPCMD="$(which hpacucli 2>/dev/null)"
			[ -z "$HPCMD" ] && HPCMD='/usr/sbin/hpacucli'
			[ ! -x "$HPCMD" ] && echo 'No CLI binary could be found!' >&2 && exit 2
		fi
	fi
	PROD_GEN="$(echo "$PROD_NAME" | grep 'Gen' | awk '{print $NF}')"
	case "$PROD_GEN" in
	(Gen8|Gen9|Gen10)
		os_disk="$(pvs -o+lv_name | grep 'rootvol' | awk '{print $1}' | tr -d '[:digit:]')"
		# check the os disk
		[ -z "$os_disk" ] && echo 'OS disk could not be found!' >&2 && exit 2
		if ! file "$os_disk" | grep -q 'block'; then 
			echo 'OS disk could not be found!' >&2 && exit 2
		fi

		# read the controller configuration and store the results into an array which will be used to identify the os disk slot,array,pd and raid
		LD_ARRAY=($($HPCMD ctrl all show config|grep 'Slot\|Array\|logicaldrive'|awk '/Slot/{for (x=1;x<=NF;x++) if ($x=="Slot") SLOT=$(x+1);getline;} /Array/{for (x=1;x<=NF;x++) if ($x=="Array") ARRAY=$(x+1);getline;} /logicaldrive/{for (x=1;x<=NF;x++) if ($x=="logicaldrive") LD=$(x+1); else if ($x=="RAID") RAID=$(x+1); gsub(/,/,"",RAID); print SLOT";"ARRAY";"LD";"RAID}'))
		for logical_drive_entry in "${LD_ARRAY[@]}"; do
			SLOT=''
			ARRAY=''
			LD=''
			RAID=''
			SLOT=$(echo "$logical_drive_entry" | cut -d';' -f1)
			ARRAY=$(echo "$logical_drive_entry" | cut -d';' -f2)
			LD=$(echo "$logical_drive_entry" | cut -d';' -f3)
			RAID=$(echo "$logical_drive_entry" | cut -d';' -f4)
			validate_fields
			disk_name=$($HPCMD ctrl slot="$SLOT" ld "$LD" show | grep 'Disk Name:' | awk '{print $NF}')
			if [ "${disk_name}" = "${os_disk}" ]; then
				os_disk_slot="$SLOT"
				os_disk_array="$ARRAY"
				os_disk_logicaldisk="$LD"
				os_disk_RAID="$RAID"
				# break from for loop
				break 
			fi
		done

		# check if there are any problems related to the smart arrays
		if $HPCMD ctrl all show config|grep -q PROBLEM; then
			os_disk_status='PROBLEM'
		else
			case "${os_disk_RAID}" in
			(0)
				# we are in RAID 0 mode so we need check for the Backup drive (or we can check for the array status $HPCMD slot=0 Array A show | grep 'Array Type:')
				for logical_drive_entry in "${LD_ARRAY[@]}"; do
					case "$logical_drive_entry" in
					(${os_disk_slot}\;[A-Z]\;[0-9]\;${os_disk_RAID}|${os_disk_slot}\;[A-Z]\;[0-9][0-9]\;${os_disk_RAID})
						if [ "$logical_drive_entry" != "${os_disk_slot};${os_disk_array};${os_disk_logicaldisk};${os_disk_RAID}" ]; then
							SLOT=''
							ARRAY=''
							LD=''
							RAID=''
							SLOT=$(echo "$logical_drive_entry" | cut -d';' -f1)
							ARRAY=$(echo "$logical_drive_entry" | cut -d';' -f2)
							LD=$(echo "$logical_drive_entry" | cut -d';' -f3)
							RAID=$(echo "$logical_drive_entry" | cut -d';' -f4)
							validate_fields
							drive_type=$($HPCMD ctrl slot="$SLOT" ld "$LD" show | grep 'Drive Type:' | awk -F': ' '{print $NF}')
							case "$drive_type" in 
							(Backup\ logical\ drive)
									# we have found the Backup drive on the same slot 
									os_disk_status='BACKUP'
									# break from for loop
									break
								;;
							(*) :
								;;
							esac
						fi
						;;
					(*) :
						;;
					esac
				done
				;;
			(1)
				# we are in RAID 1 mode so we need to check the status of the physical disks
				if $HPCMD ctrl slot="${os_disk_slot}" pd all show status|grep -q Rebuilding; then
					os_disk_status='REBUILDING'
				else 
					os_disk_status='MIRRORED'
				fi
				;;
			(*)
				echo "[ERROR] RAID ${os_disk_RAID} not supported for OS disk!" >&2 && exit 2
				''
			esac
		fi

		case "$ARG1" in
		(status)
			case "$os_disk_status" in
			(BACKUP)
				echo 'OS DISK is in SPLIT mode'
				;;
			(PROBLEM)
				echo 'PROBLEMS found! Please check manually!'
				;;
			(REBUILDING)
				echo 'MIRROR REBUILDING is in PROGRESS'
				;;
			(MIRRORED)
				echo 'OS DISK is in MIRROR mode'
				;;
			(*) 
			    echo 'OS DISK is in an UNKOWN/UNSUPPORTED mode!'
				;;
			esac
			;; 
		(split)
			case "$os_disk_status" in
			(BACKUP)
				echo '[ERROR] OS DISK is already in SPLIT mode!' >&2 && exit 2
				;;
			(PROBLEM)
				echo '[ERROR] PROBLEMS found! Please check manually!' >&2 && exit 2
				;;
			(REBUILDING)
				echo '[ERROR] MIRROR REBUILDING is in PROGRESS' >&2 && exit 2
				;;
			(MIRRORED)
				CMD="$HPCMD controller slot=$os_disk_slot Array $os_disk_array splitmirror action=splitwithbackup"
				echo "$CMD"
				exec echo y|$CMD
				;;
			(*)
			    echo '[ERROR] OS DISK is in an UNKOWN/UNSUPPORTED mode!' >&2 && exit 2
				;;
			esac
			;;
		(remirror)
			case "$os_disk_status" in
			(BACKUP) 
				CMD="$HPCMD controller slot=$os_disk_slot Array $os_disk_array splitmirror action=remirror"
				echo "$CMD"
				exec echo y|$CMD
				;;
			(PROBLEM)
				echo '[ERROR] PROBLEMS found! Please check manually!' >&2 && exit 2
				;;
			(REBUILDING)
				echo '[ERROR] MIRROR REBUILDING is in PROGRESS' >&2 && exit 2
				;;
			(MIRRORED)
				echo '[ERROR] OS DISK is already in MIRROR mode!' >&2 && exit 2
				;;
			(*)
			    echo '[ERROR] OS DISK is in an UNKOWN/UNSUPPORTED mode!' >&2 && exit 2
				;;
			esac
			;;
		(activatebackup)
			case "$os_disk_status" in
			(BACKUP) 
				CMD="$HPCMD controller slot=$os_disk_slot Array $os_disk_array splitmirror action=activatebackup"
				echo "$CMD"
				exec echo y|$CMD
				;;
			(PROBLEM)
				echo '[ERROR] PROBLEMS found! Please check manually!' >&2 && exit 2
				;;
			(REBUILDING)
				echo '[ERROR] MIRROR REBUILDING is in PROGRESS' >&2 && exit 2
				;;
			(MIRRORED)
				echo '[ERROR] OS DISK is in MIRROR mode!' >&2 && exit 2
				;;
			(*)
			    echo '[ERROR] OS DISK is in an UNKOWN/UNSUPPORTED mode!' >&2 && exit 2
				;;
			esac
			;;
		(*) :
			;;
		esac
		;;
	*)
		echo 'Generation is below Gen8.' >&2 && exit 0
		;;
	esac
else
	echo 'Hardware not supported.' >&2 && exit 0
fi