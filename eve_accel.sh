#!/bin/bash

# eve_accel.sh version 1.0.0-beta (10/03/2025)
# Script for accelarating eve.py genome analysis (Chuck Sindelar, YCRC)
# Use 'eve_accel.sh' for help

# defaults (edit to taste)
EVE=/gpfs/gibbs/project/powell/db2533/eve-x/python/evex.py
EVE_MODULES=(miniconda SAMtools)
EVE_CONDA_ENV=EVE_V2

PARTITION=day
CPUS_PER_TASK=16
MEM_PER_CPU=5G
TIME=24:00:00

NUKE=''               # Set to any string to activate

SPECIMENS_DIR=''
BAM_FILE=''
CONFIG=''
RESTART_ID=''

###############################################################
# No need to change below here
###############################################################

# Strict checking for shell errors
# set -euo pipefail
# trap 'echo "Error: eve.sh failed on line $LINENO with exit code $?" >&2' ERR

RUN_SCRIPT=eve_run_single.sh
JOBLIST=eve_dsq_joblist.sh
DSQ_SCRIPT=eve_dsq.sh
POSTPROCESS_SCRIPT=eve_postprocess.sh
SUBMIT_SCRIPT=eve_submit.sh

JOB_ARRAY_INDEX=1

ORIG_DIR=`pwd -P`

function usage_exit() {
    echo 'This script does a "fast run" for evex.py'
    echo 'Usage:'
    echo 'eve_accel.sh  [ --config <PATH-TO/config.py]      # default: looks in (1) current dir; (2) <eve dir>'
    echo '              [ --specimens_dir <dir>]            # default: from config.py'
    echo '              [ --bam <PATH-TO/one_bam_file.bam]  # default: none'
    echo ''
    echo '              [ --partition <slurm partition> ]   # default: '${PARTITION}
    echo '              [ --cpus_per_task <num cpus> ]      # default: '${CPUS_PER_TASK}
    echo '              [ --mem_per_cpu <mem_per_cpu> ]     # default: '${MEM_PER_CPU}
    echo '              [ --time <job time limit> ]         # default: '${TIME}
    echo ''
    echo '              [ --eve_conda_env <conda env name>] # default: '${EVE_CONDA_ENV}
    echo '              [ --eve_module <module> ]           # default: '${EVE_MODULES[@]}
    echo '              [ --eve <PATH-TO/evex.py> ]       # default: '${EVE}
    echo ''
    if [[ "$0" != "${BASH_SOURCE}" ]]; then
	return
    else
	exit
    fi
}

if [[ "$0" != "${BASH_SOURCE}" ]]; then
    echo 'Please do not source this script; for help, please use "eve.sh -h"'
    echo 'Please be sure it is made executable by using "chmod u+x eve.sh", if necessary'
    return 1 2>/dev/null || exit 1
fi

# If no arguments given or help requested, print help message and exit
if [[ $# -gt 0 && ($1 == '-h' || ( $1 =~ '--h' && '--help' =~ $1) ) ]]; then
    usage_exit
fi

# parse flags
while [[ $# -gt 0 ]]; do
    case "$1" in
        --partition)
            PARTITION="$2"
            shift 2
            ;;
        --cpus_per_task)
            CPUS_PER_TASK="$2"
            shift 2
            ;;
        --mem_per_cpu)
            MEM_PER_CPU="$2"
            shift 2
            ;;
        --time)
            TIME="$2"
            shift 2
            ;;
        --bam)
            BAM_FILE="$2"
            shift 2
            ;;
        --specimens_dir)
            SPECIMENS_DIR="$2"
            shift 2
            ;;
        --config)
            CONFIG="$2"
            shift 2
            ;;
        --eve)
            EVE="$2"
            shift 2
            ;;
        --eve_conda_env)
            EVE_CONDA_ENV="$2"
            shift 2
            ;;
        --run_script)
            RUN_SCRIPT="$2"
            shift 2
            ;;
        --restart_id)
            RESTART_ID="$2"
            shift 2
            ;;
        --nuke)
            NUKE=1
            shift 1
            ;;
        -*|--*)
            echo "Unknown option $1"
            exit 1
            ;;
        *)
            echo "Unexpected positional argument: $1"
            exit 1
            ;;
    esac
done

if [[ ( -f ${RUN_SCRIPT} || -f ${JOBLIST} || -f ${DSQ_SCRIPT} ) && -z ${NUKE} && -z ${RESTART_ID} ]] ; then
    echo 'Error: job scripts "'${RUN_SCRIPT}'" and/or "'$JOBLIST'" and/or "'${DSQ_SCRIPT}'" already exist. To overwrite, use --nuke'
    exit 1
fi

if [[ ! -f $EVE ]] ; then
    echo 'Error: cannot find the eve.py/evex.py python script: "'$EVE'"'
    exit 1
fi
cd `dirname "$EVE"`
EVE_PYTHON_DIR=`pwd -P`
cd $ORIG_DIR

if [[ -z $CONFIG ]] ; then
    if [[ -f ${ORIG_DIR}/config.py ]] ; then
	CONFIG=${ORIG_DIR}/config.py
    else
	CONFIG="${EVE_PYTHON_DIR}/config.py"
    fi
fi
if [[ ! -f $CONFIG ]] ; then
    echo 'Error: cannot find the config.py file: "'$CONFIG'"'
    exit 1
fi
cd `dirname "${CONFIG}"`
CONFIG=`pwd -P`/config.py
cd $ORIG_DIR

if [[ -z ${SPECIMENS_DIR} ]] ; then
    # SPECIMENS_DIR="$(python3 -c 'from config import *; print(SPECIMENS_DIR)')"
    
    SPECIMENS_DIR=`
module load ${EVE_MODULES[@]};
conda run --no-capture-output -n "${EVE_CONDA_ENV}" python - << EOF
import sys, os
sys.path.insert(0, os.getcwd())
sys.path.append('${EVE_PYTHON_DIR}');
from config import *;
print(SPECIMENS_DIR);
EOF` && {
	echo 'Read SPECIMENS_DIR from the config file' >& /dev/null
    }
		          
    # Remove annoying trailing slash
    SPECIMENS_DIR="${SPECIMENS_DIR%/}"
    if [[ -z ${SPECIMENS_DIR} ]] ; then
	echo 'Error: SPECIMENS_DIR definition not found in the config file:'
	echo $CONFIG
	exit 1
    fi
fi

if [[ -n ${BAM_FILE} ]] ; then
    if [[ ! -f $BAM_FILE ]] ; then
	echo 'Error: cannot find the bam file: "'$SBAM_FILE'"'
	exit 1
    fi
    cd `dirname "$BAM_FILE"`
    SPECIMENS_DIR=`pwd -P`
    cd $ORIG_DIR
    BAM_FILE=${SPECIMENS_DIR}/`basename $BAM_FILE`
fi

if [[ ! -d ${SPECIMENS_DIR} ]] ; then
    echo 'Error: SPECIMENS_DIR not found:'
    echo '  '$SPECIMENS_DIR
    exit 1
fi

if [[ -z ${BAM_FILE} && -z `/bin/ls ${SPECIMENS_DIR}/* 2> /dev/null` ]] ; then
    echo 'Error: no BAM files can be found in the SPECIMENS_DIR: '${SPECIMENS_DIR}
    exit 1
fi
    
# Define other needed bash variables
# RESULTS_DIR="$(python3 -c 'from config import *; print(RESULTS_DIR)')"

RESULTS_DIR=`
module load ${EVE_MODULES[@]};
conda run --no-capture-output -n "${EVE_CONDA_ENV}" python - << EOF
import sys, os
sys.path.insert(0, os.getcwd())
sys.path.append('${EVE_PYTHON_DIR}');
from config import *;
print(RESULTS_DIR);
EOF` && {
	echo ' Read RESULTS_DIR from the config file' >& /dev/null
    }

# Remove annoying trailing slash
if [[ -n `echo ${RESULTS_DIR} | grep '[/]$'` ]] ; then
    RESULTS_DIR="${RESULTS_DIR%/}"
else
    echo 'Ooops... evex.py  needs you to add a trailing slash to RESULTS_DIR your config.py file:'
    echo 'RESULTS_DIR = ' ${RESULTS_DIR}
    exit 1
fi

TMP_ROOT=/tmp/${USER}/$(mktemp --dry-run -d EVE.XXXXXX)/bam${JOB_ARRAY_INDEX}
TMP_SPECIMENS=`basename ${SPECIMENS_DIR}`
TMP_RESULTS=`basename ${RESULTS_DIR}`

skip_cp=0
# Specify a restart if possible- meaning, skip the long copy to the fast temporary directory
if [[ -n $RESTART_ID ]] ; then
    if [[ -z ${BAM_FILE} ]] ; then
       echo 'Error: restart requested, but this is only allowed for single bam files via --bam'
       exit 1
    fi
    
    # Check if the indicated run exists
    TMP_ROOT=/tmp/${USER}/EVE.${RESTART_ID}/bam${JOB_ARRAY_INDEX}
    if [[ ! -d ${TMP_ROOT} ]] ; then
	echo 'Error: the indicated restart directory does not exist: '${TMP_ROOT}
	echo 'Available possibilities:'
	/bin/ls -d /tmp/${USER}/EVE.*/bam*
	exit 1
    fi

    # Clear out any old, incomplete results
    if [[ -d ${TMP_ROOT}/${TMP_RESULTS} ]] ; then
	echo 'Clearing out old results in '${TMP_ROOT}/${TMP_RESULTS}
	/bin/rm -r ${TMP_ROOT}/${TMP_RESULTS}
    fi

    # Previous run exists, check if the slow copy has been successfully completed already;
    # Allow the copy step to be skipped if all BAM files are already present in the fast temp dir
    skip_cp=1
    for f in ${BAM_FILE}* ; do
	if [[ ! -f ${TMP_ROOT}/${TMP_SPECIMENS}/`basename $f` ]] ; then
	    skip_cp=0
	fi
    done
    if [[ ${skip_cp} == 1 ]] ; then
	echo 'Restarting from:'
	echo '  '${TMP_ROOT}
    else
	echo 'Note, restart skipped because Bam files were not all present in:'
	echo '  '${TMP_ROOT}/${TMP_SPECIMENS}
    fi
fi

# Create an accessory bash script for customizing the config.py.
#  -> This is used below to adjust TMP_ROOT and SPECIMENS_DIR to work in fast local storage.
if [[ ! -f ${ORIG_DIR}/sub_var_in_config.sh ]] ; then
    cat > ${ORIG_DIR}/sub_var_in_config.sh <<EOF
function sub_var_in_config() {
    # This function expects two input arguments:
    #  the variable name, the new value, and a python-style config file.
    # It will read the python-style config file from the standard input and
    #  modify the contents so the variable is set to the new value.
    awk -v var=\$1 -v new_val=\$2 '
	   { 
	     if(\$0 ~ "^[ ]*"var"[ ]*[=]") {
	       print("# " \$0)
	       print var "='\''" new_val "'\''"
	     } else
	       print;
	   }'
}
EOF
fi

# Create the script to run evex.py.
# Note that the #SBATCH directives are not used if this is a parallel job (dsq); see below
cat > ${RUN_SCRIPT} << RUN_SCRIPT_EOF
#!/bin/bash
#SBATCH --partition ${PARTITION}
#SBATCH --cpus-per-task ${CPUS_PER_TASK}
#SBATCH --mem-per-cpu ${MEM_PER_CPU}
#SBATCH --time ${TIME}

# Evex.sh setup:
# SPECIMENS_DIR  = $SPECIMENS_DIR
# CONFIG         = $CONFIG
# EVE            = $EVE

# Set by eve.sh:
TMP_ROOT=${TMP_ROOT}
JOB_ARRAY_INDEX=${JOB_ARRAY_INDEX}
ORIG_DIR=$ORIG_DIR
BAM_FILE=(${BAM_FILE})

# Create a fast temporary directory
mkdir -p \${TMP_ROOT}/${TMP_SPECIMENS}

###############################################
# The following funky code block is needed to work within a slurm job array. It does the following:
#  1. Allows the caller to override the above shell variables TMP_ROOT and BAM_FILE
#     using environment variables EVE_RUN_TMP_ROOT and EVE_RUN_BAM_FILE
#  2. Makes a customized config.py for running in the fast temporary directory
###############################################
    # Below: We allow the caller to override TMP_ROOT and BAM_FILE
    #  using environmental variables \$EVE_RUN_TMP_ROOT, \${EVE_JOB_ARRAY_INDEX} and \$EVE_RUN_BAM_FILE
    if [[ -n \${EVE_RUN_JOB_ARRAY_INDEX} ]] ; then
	# Inherit from the caller
	JOB_ARRAY_INDEX=(\${EVE_RUN_JOB_ARRAY_INDEX})
    fi

    if [[ -n \$EVE_RUN_TMP_ROOT_HEADER ]] ; then
	# Inherit from the caller
	TMP_ROOT=\${EVE_RUN_TMP_ROOT_HEADER}/bam\${JOB_ARRAY_INDEX}
    fi

    if [[ -n \${EVE_RUN_BAM_FILE} ]] ; then
	# Inherit from the caller
	BAM_FILE=(\${EVE_RUN_BAM_FILE})
    fi

    cd \$ORIG_DIR
    # Source sub_var_in_config.sh (created above) to define bash function sub_var_in_config()
    source sub_var_in_config.sh

    # Make a customized config.py in the fast temporary directory
    #  DO NOT FORGET THE TRAILING SLASHES!!!
    cat $CONFIG | sub_var_in_config SPECIMENS_DIR $TMP_SPECIMENS/ \
     | sub_var_in_config ROOT_DIR \${TMP_ROOT}/ \
     > \${TMP_ROOT}/config.py
###############################################
# End of funky code block
###############################################

echo 'Processing Bam file: '\${BAM_FILE}' from '`pwd`
echo 'Fast temporary run directory: '\${TMP_ROOT}

# Load miniconda and activate the eve environment
echo 'Loading modules and the conda environment...'
module load ${EVE_MODULES[@]}
conda activate ${EVE_CONDA_ENV}

# Copy the bam files into the fast temporary directory
# Note, the eve.sh '--restart' option controls the logic below and will cause eve.sh to skip this copy step
if [[ $skip_cp -eq 0 ]] ; then
   echo 'Copying the bam files to the fast temporary directory...'
   /bin/cp \${BAM_FILE}* \${TMP_ROOT}/${TMP_SPECIMENS}
fi

# Go to the temporary directory and run eve
# Note, we use special python magicks so that eve finds the local config.py
#  rather than the one in the original evex.py script directory

cd \${TMP_ROOT}

# Note, this will bomb out if the results directory already exists
echo 'Running '`basename $EVE`
conda run --no-capture-output -n "${EVE_CONDA_ENV}" python - << EOF
import sys, os
sys.path.insert(0, os.getcwd())
sys.path.append('${EVE_PYTHON_DIR}')
import evex
EOF

# Copy results from the fast temporary directory
echo Using rsync to transfer results and logfiles to: ${RESULTS_DIR}
rsync -a --info=progress2 ${TMP_RESULTS} `dirname ${RESULTS_DIR}`

# Save the eve logfiles in separate directories, in case their names aren't unique
logfile_dest=\${ORIG_DIR}/log/log_dsq\${JOB_ARRAY_INDEX}
mkdir -p \${logfile_dest}
# Trailing slash puts the contents of log/ into the destination
echo rsync -a --info=progress2 log/ \${logfile_dest}
rsync -a --info=progress2 log/ config.py \${logfile_dest}

echo 'Purging temporary files...'
cd \${ORIG_DIR}
/bin/rm -r \${TMP_ROOT}

echo 'All done!'

cd ${ORIG_DIR}

RUN_SCRIPT_EOF

######################################
# Finally, make the actual run scripts
######################################
if [[ -n ${BAM_FILE} ]] ; then
    # Processing a single BAM file only
    echo 'Script "'${RUN_SCRIPT}'" has been set up so it will run in the fast temporary directory: '${TMP_ROOT}
    echo ' -> You may submit with "sbatch '${RUN_SCRIPT}'"'
else
    # Otherwise, process in parallel with dSQ
    module load dSQ

    [[ -f ${JOBLIST} ]] && /bin/rm ${JOBLIST}
    [[ -f ${DSQ_SCRIPT} ]] && /bin/rm ${DSQ_SCRIPT}

    j=0
    for b in ${SPECIMENS_DIR}/*bam; do
	
	echo "export EVE_RUN_BAM_FILE=${b} ; export EVE_RUN_TMP_ROOT_HEADER=`dirname ${TMP_ROOT}` ; EVE_RUN_JOB_ARRAY_INDEX=${j} ; source ${RUN_SCRIPT}"  >> ${JOBLIST}
	(( j = $j + 1 ))
    done

    # Run dSQ to make the parallel batch script
    dsq_output="$(dsq --job-file $JOBLIST --time ${TIME} --mem-per-cpu=${MEM_PER_CPU} --cpus-per-task=${CPUS_PER_TASK} --partition=${PARTITION} --requeue --batch-file ${DSQ_SCRIPT} --output dsq-eve-%A_%a-%N.out --job-name dsq-eve-${TMP_SPECIMENS})"

    # Make a post processing script that runs the final eve analysis.
    #  Note, this requires all the bam scripts to have been analyzed first.
    #  The parallel step does some of this, but can't do the global part
    cat > ${POSTPROCESS_SCRIPT} << POSTPROCESS_EOF
#!/bin/bash
#SBATCH --mem=10G --cpus-per-task=1 --partition=devel -t 6:00:00

echo 'Running global post-analysis'

ORIG_DIR=$ORIG_DIR

# Source sub_var_in_config.sh (created above) to define bash function sub_var_in_config()
source sub_var_in_config.sh

# Now we 'trick' evex.py to ignore the specimens folder, so it only sees the
#   (now populated) results folder
# To do this, we set up a new temporary job folder with a modifed config.py
#  that points SPECIMENS_DIR to this location (which has no bam files)
POSTPROCESS_DIR=\$PWD/postprocess_tmp
mkdir -p \${POSTPROCESS_DIR}
cd \${POSTPROCESS_DIR}
cat $CONFIG | sub_var_in_config SPECIMENS_DIR \${POSTPROCESS_DIR}/ > config.py

# Load miniconda and activate the eve environment
echo 'Loading modules and the conda environment...'
module load ${EVE_MODULES[@]}
conda activate ${EVE_CONDA_ENV}

# Script to convince evex.py to read config.py from the current directory
cat > run_evex.py <<'PYEOF'
import sys, os
sys.path.insert(0, os.getcwd())
sys.path.append('/gpfs/gibbs/project/powell/db2533/eve-x/python')
import evex
PYEOF

# Run eve.py, using 'stdbuf' to make sure the output is written to the log line by line;
#  otherwise there may be long delays in the log updates.
echo 'Running '`basename $EVE`
stdbuf -o L sh -c 'yes y | conda run --no-capture-output -n ${EVE_CONDA_ENV} python run_evex.py'

cd \${ORIG_DIR}
POSTPROCESS_EOF

cat > ${SUBMIT_SCRIPT} <<SUBMIT_EOF
#!/bin/bash

# Submit first job and capture job ID
jobid1=\$(sbatch ${DSQ_SCRIPT} | awk '{print \$4}')
echo "Parallel processing: submitted ${DSQ_SCRIPT} with JobID: \$jobid1"

# Submit second job, making it depend on successful completion of job1
jobid2=\$(sbatch --dependency=afterok:\$jobid1 ${POSTPROCESS_SCRIPT} | awk '{print \$4}')
echo "Global post-analysis job is scheduled to run afterwards with JobID: \$jobid2"
    
SUBMIT_EOF

    echo ''
    echo 'Script '${SUBMIT_SCRIPT}' has been set up to run in parallel using dsq (job arrays)'
    echo '  with a second postprocessing step to be run afterwards automatically'
    echo '  -> You may submit with "source '${SUBMIT_SCRIPT}'"'
    echo ''
    echo 'Notes:'
    echo '  1. Alternatively, you may do the submissions manually with:'
    echo "        sbatch ${DSQ_SCRIPT}"
    echo '        # Then, after it finishes:'
    echo "        sbatch ${POSTPROCESS_SCRIPT}"
    echo '  2. You may want to check "'${JOBLIST}'" to make sure it will process all your data.'
    echo '  3. Before submitting you can also further adjust the #SBATCH directives in '
    echo '     scripts '${DSQ_SCRIPT}' and '${POSTPROCESS_SCRIPT}' to taste.'
    echo '     (alternatively, use the corresponding eve_accel.sh input flags)'
    echo ''
fi
