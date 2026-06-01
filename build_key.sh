#!/bin/bash

function usage {
    echo "Usage: $(basename $0) -e fqdn1,fqdn2,.. -d fqdn3,fqdn4,.. -h
           -e fqdn1,fqdn2...  enable build key'
           -d fqdn3,fqdn4...  disable build key'
           -h help'
       Please use hostname as it is registered in satellite (Usually with fqdn). This is not being checked by the script." 1>&2
    exit 1
}

if which hammer &>/dev/null; then
    RUNS_ON_SAT=true
    echo "hammer available, script is run from satellite/capsule"
elif which bssh &>/dev/null; then
    echo "bssh available, script is run from build server"
else
    echo "Error: Script must be run either from satellite/capsule or build server" 1>&2
    exit 1
fi

# Error if no arguments given at all
if [[ ${#} -eq 0 ]]; then
    echo "Error: no arguments given" 1>&2
    usage
fi

# Define list of arguments expected in the input
optstring=':e:d:h'
# Parse arguments
while getopts "${optstring}" arg; do
    case "${arg}" in
    e)
        # Workaround: Check if parameter starts with "-", then it's not a valid argument
        if grep -q ^\- <<< "${OPTARG}"; then
            echo "Error: option -$arg requires an argument" 1>&2
            usage
        fi
        # ,, Make hostnames lowercase
        HOSTS_ENABLE="${OPTARG,,}"
        ;;
    d)
        # Workaround: Check if parameter starts with "-", then it's not a valid argument
        if grep -q ^\- <<< "${OPTARG}"; then
            echo "Error: option -$arg requires an argument" 1>&2
            usage
        fi
        HOSTS_DISABLE="${OPTARG,,}"
        ;;
    h)
        usage
        ;;
    *)
        if [[ "$OPTARG" = "e" ]]; then
            echo 'Error: option "-e" requires an argument' 1>&2
            usage
        elif [[ "$OPTARG" = "d" ]]; then
            echo 'Error: option "-d" requires an argument' 1>&2
            usage
        fi
        echo "Error: invalid option: -${OPTARG}." 1>&2
        usage
        ;;
    esac
done

if [[ -z "$HOSTS_ENABLE" && -z "$HOSTS_DISABLE" ]]; then
    echo "Error: you need specify at least one of the \"-e\" or \"-d\" parameters" 1>&2
    usage
fi

function run_hammer(){
    echo "$1" 1>&2
    if [[ $RUNS_ON_SAT ]]; then
        eval "$1"
    else
        bssh vosat6avr "$1"
    fi
    if [[ "$?" -ne 0 ]]; then
        echo "Error: failure while executing $1" 1>&2
        #exit 1
    fi
}

echo "getting list of \"activate_build_key\" overrides from satellite, please be patient for ~30 seconds"
HAMMER_COMMAND="hammer sc-param info --puppet-class vfgosshrootkeys --name activate_build_key"
# Stores the list of build key overrides fetched from vosat6avr
ACTIVE_BUILD_KEY_OVERRIDES="$(run_hammer "$HAMMER_COMMAND")"
echo

# Stores a list of hosts where puppet needs to be run
RUN_PUPPET_HERE=""

function enable_build_key(){
    for host in "$@"; do
      # Override is true already, do nothing
        if grep -i -A1 "Match: fqdn=$host" <<< "$ACTIVE_BUILD_KEY_OVERRIDES" | grep -qo 'true$'; then
            echo "override for host $host is true, nothing to do"
            echo
        else
          # If override exists as "false", remove it first
            if grep -i -A1 "Match: fqdn=$host" <<< "$ACTIVE_BUILD_KEY_OVERRIDES" | grep -qo 'false$'; then
                ID=$(grep -i -B1 "Match: fqdn=$host" <<< "$ACTIVE_BUILD_KEY_OVERRIDES" | grep -o '[[:digit:]]*$')
                echo "override for host $host is set to \"false\", removing override id $ID..."
                HAMMER_COMMAND="hammer sc-param remove-matcher --puppet-class vfgosshrootkeys --smart-class-parameter activate_build_key --id $ID"
                run_hammer "$HAMMER_COMMAND"
                echo
            fi
            echo "adding override for host $host"
            HAMMER_COMMAND="hammer sc-param add-matcher --puppet-class vfgosshrootkeys --smart-class-parameter activate_build_key --value true --match fqdn=$host"
            run_hammer "$HAMMER_COMMAND"
            RUN_PUPPET_HERE+=" $host"
            echo
        fi
    done
}

function disable_build_key(){
    for host in "$@"; do
      # Override is true, remove it
        if grep -i -A1 "Match: fqdn=$host" <<< "$ACTIVE_BUILD_KEY_OVERRIDES" | grep -qo 'true$'; then
            ID=$(grep -i -B1 "Match: fqdn=$host" <<< "$ACTIVE_BUILD_KEY_OVERRIDES" | grep -o '[[:digit:]]*$')
            echo "override for host $host is true, ID is $ID, removing..."
            HAMMER_COMMAND="hammer sc-param remove-matcher --puppet-class vfgosshrootkeys --smart-class-parameter activate_build_key --id $ID"
            run_hammer "$HAMMER_COMMAND"
            RUN_PUPPET_HERE+=" $host"
            echo
         else
            echo "no override for host $host or override is \"false\" already, nothing to do"
        fi
    done
}

# Call "enable_build_key()", Substitute comma with space
if [[ -n "$HOSTS_ENABLE" ]]; then
    enable_build_key ${HOSTS_ENABLE//,/ }
fi

# Call "disable_build_key()", Substitute comma with space
if [[ -n "$HOSTS_DISABLE" ]]; then
    disable_build_key ${HOSTS_DISABLE//,/ }
fi

# Run puppet where required:
if [[ -z "$RUN_PUPPET_HERE" ]]; then
    echo "no changes done"
else
    for host in $RUN_PUPPET_HERE; do
        echo "running puppet on host $host"
        HAMMER_COMMAND="hammer job-invocation create --job-template \"Puppet Run Once - Script Default\" --search-query \"name ~ $host\""
        run_hammer "$HAMMER_COMMAND"
        echo
    done
    echo
fi
