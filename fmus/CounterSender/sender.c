/*
 * CounterSender — FMI 3.0 Co-Simulation FMU.
 *
 * Variables
 *   out_val      Int32 output, value reference 1
 *   start_count  Int32 fixed parameter, value reference 2, default 0
 *
 * The counter starts at start_count. Each fmi3DoStep adds 1 and stores the
 * result in out_val. The SIL Kit FMU Importer reads out_val after doStep and
 * publishes it on the topic configured for that variable (see
 * config/Sender.importer.yaml). The default topic name is "Counter".
 *
 * t in the printed line is currentCommunicationPoint, the start of the
 * communication interval passed to fmi3DoStep, in seconds.
 */

#include <inttypes.h>

#include "fmu3_cs.h"

enum { VR_OUT_VAL = 1, VR_START_COUNT = 2 };

static void sender_reset(FmuInstance* instance) {
    instance->start_count = 0;
    instance->counter = 0;
    instance->out_val = 0;
}

static fmi3Status sender_exit_initialization(FmuInstance* instance) {
    /* Parameters have already been applied by the importer, if any. */
    instance->counter = instance->start_count;
    instance->out_val = instance->start_count;
    return fmi3OK;
}

static fmi3Status sender_do_step(FmuInstance* instance,
                                 fmi3Float64 currentCommunicationPoint,
                                 fmi3Float64 communicationStepSize) {
    (void)communicationStepSize;
    instance->counter = (fmi3Int32)((int64_t)instance->counter + 1);
    instance->out_val = instance->counter;
    fmu_printf(instance,
               "[Sender] t=%.3f s sent %" PRId32,
               currentCommunicationPoint,
               instance->out_val);
    return fmi3OK;
}

static fmi3Status sender_get_int32(FmuInstance* instance,
                                   const fmi3ValueReference valueReferences[],
                                   size_t nValueReferences,
                                   fmi3Int32 values[],
                                   size_t nValues) {
    size_t i;
    if (nValueReferences != nValues) {
        return fmi3Error;
    }
    for (i = 0; i < nValueReferences; i++) {
        if (valueReferences[i] == VR_OUT_VAL) {
            values[i] = instance->out_val;
        } else if (valueReferences[i] == VR_START_COUNT) {
            values[i] = instance->start_count;
        } else {
            return fmi3Error;
        }
    }
    return fmi3OK;
}

static fmi3Status sender_set_int32(FmuInstance* instance,
                                   const fmi3ValueReference valueReferences[],
                                   size_t nValueReferences,
                                   const fmi3Int32 values[],
                                   size_t nValues) {
    size_t i;
    if (nValueReferences != nValues) {
        return fmi3Error;
    }
    for (i = 0; i < nValueReferences; i++) {
        if (valueReferences[i] != VR_START_COUNT) {
            return fmi3Error;
        }
        /* fixed parameter: only before the simulation steps start */
        if (instance->state == FMU_STATE_STEP ||
            instance->state == FMU_STATE_TERMINATED ||
            instance->state == FMU_STATE_ERROR) {
            return fmi3Error;
        }
        instance->start_count = values[i];
    }
    return fmi3OK;
}

const FmuModel g_fmu_model = {
    "CounterSender",
    "counter-sender-1",
    sender_reset,
    sender_exit_initialization,
    sender_do_step,
    sender_get_int32,
    sender_set_int32
};
