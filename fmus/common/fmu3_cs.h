#ifndef FMU3_CS_H
#define FMU3_CS_H

/*
 * Shared FMI 3.0 Co-Simulation glue for the counter example.
 *
 * sender.c and receiver.c each supply one g_fmu_model. The functions in
 * fmu3_cs.c are the symbols the SIL Kit FMU Importer loads with dlopen
 * (fmi3InstantiateCoSimulation, fmi3DoStep, fmi3GetInt32, ...).
 */

#include <stdarg.h>

#include "fmi3FunctionTypes.h"
#include "fmi3PlatformTypes.h"

#ifdef __cplusplus
extern "C" {
#endif

enum {
    FMU_STATE_INSTANTIATED = 1,
    FMU_STATE_CONFIGURATION,
    FMU_STATE_INITIALIZATION,
    FMU_STATE_STEP,
    FMU_STATE_TERMINATED,
    FMU_STATE_ERROR
};

typedef struct FmuInstance FmuInstance;

typedef struct FmuModel {
    const char* modelName;
    const char* instantiationToken;
    void (*reset)(FmuInstance* instance);
    fmi3Status (*exit_initialization)(FmuInstance* instance);
    fmi3Status (*do_step)(FmuInstance* instance,
                          fmi3Float64 currentCommunicationPoint,
                          fmi3Float64 communicationStepSize);
    fmi3Status (*get_int32)(FmuInstance* instance,
                            const fmi3ValueReference valueReferences[],
                            size_t nValueReferences,
                            fmi3Int32 values[],
                            size_t nValues);
    fmi3Status (*set_int32)(FmuInstance* instance,
                            const fmi3ValueReference valueReferences[],
                            size_t nValueReferences,
                            const fmi3Int32 values[],
                            size_t nValues);
} FmuModel;

struct FmuInstance {
    char* instanceName;
    fmi3Boolean loggingOn;
    fmi3LogMessageCallback logMessage;
    fmi3InstanceEnvironment environment;
    int state;
    const FmuModel* model;
    size_t nCategories;
    char* categories[16];
    /* FMI independent variable. Both models keep communication time here. */
    fmi3Float64 time;
    /* Named fields used by one model or the other. Unused fields stay 0. */
    fmi3Int32 start_count;
    fmi3Int32 counter;
    fmi3Int32 out_val;
    fmi3Int32 in_val;
};

#if defined(__GNUC__)
__attribute__((format(printf, 2, 3)))
#endif
void fmu_printf(FmuInstance* instance, const char* fmt, ...);

extern const FmuModel g_fmu_model;

#ifdef __cplusplus
}
#endif

#endif /* FMU3_CS_H */
