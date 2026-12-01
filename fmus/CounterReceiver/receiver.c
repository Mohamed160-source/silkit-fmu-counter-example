/*
 * CounterReceiver — FMI 3.0 Co-Simulation FMU.
 *
 * Variables
 *   in_val  Int32 input, value reference 1, default 0
 *
 * The SIL Kit FMU Importer writes in_val from the configured topic before
 * each fmi3DoStep (last sample wins). doStep prints that value. It does not
 * change it.
 *
 * The compiled default is 0, matching start="0" in modelDescription.xml.
 * This FMU does not parse the XML itself. The FMU Importer applies a new
 * initial value only when the importer YAML lists in_val under Parameters.
 *
 * t in the printed line is currentCommunicationPoint, the start of the
 * communication interval passed to fmi3DoStep, in seconds.
 */

#include <inttypes.h>

#include "fmu3_cs.h"

enum { VR_IN_VAL = 1 };

static void receiver_reset(FmuInstance* instance) {
    instance->in_val = 0;
}

static fmi3Status receiver_exit_initialization(FmuInstance* instance) {
    (void)instance;
    return fmi3OK;
}

static fmi3Status receiver_do_step(FmuInstance* instance,
                                   fmi3Float64 currentCommunicationPoint,
                                   fmi3Float64 communicationStepSize) {
    (void)communicationStepSize;
    fmu_printf(instance,
               "[Receiver] t=%.3f s received %" PRId32,
               currentCommunicationPoint,
               instance->in_val);
    return fmi3OK;
}

static fmi3Status receiver_get_int32(FmuInstance* instance,
                                     const fmi3ValueReference valueReferences[],
                                     size_t nValueReferences,
                                     fmi3Int32 values[],
                                     size_t nValues) {
    size_t i;
    if (nValueReferences != nValues) {
        return fmi3Error;
    }
    for (i = 0; i < nValueReferences; i++) {
        if (valueReferences[i] != VR_IN_VAL) {
            return fmi3Error;
        }
        values[i] = instance->in_val;
    }
    return fmi3OK;
}

static fmi3Status receiver_set_int32(FmuInstance* instance,
                                     const fmi3ValueReference valueReferences[],
                                     size_t nValueReferences,
                                     const fmi3Int32 values[],
                                     size_t nValues) {
    size_t i;
    if (nValueReferences != nValues) {
        return fmi3Error;
    }
    for (i = 0; i < nValueReferences; i++) {
        if (valueReferences[i] != VR_IN_VAL) {
            return fmi3Error;
        }
        if (instance->state == FMU_STATE_TERMINATED ||
            instance->state == FMU_STATE_ERROR) {
            return fmi3Error;
        }
        instance->in_val = values[i];
    }
    return fmi3OK;
}

const FmuModel g_fmu_model = {
    "CounterReceiver",
    "counter-receiver-1",
    receiver_reset,
    receiver_exit_initialization,
    receiver_do_step,
    receiver_get_int32,
    receiver_set_int32
};
