/*
 * FMI 3.0 Co-Simulation entry points shared by CounterSender and CounterReceiver.
 *
 * The SIL Kit FMU Importer (a .NET process) loads this shared library and
 * resolves each fmi3* symbol by name. Both FMUs therefore export the same
 * function set; the model behind them is g_fmu_model from sender.c or
 * receiver.c.
 *
 * Printing: fmu_printf writes one line with printf and fflush so it shows up
 * on the importer process stdout even when that stdout is a pipe. On Windows
 * it also WriteFile()s the process standard handle when the DLL's C runtime
 * is not attached to that handle (typical for a MinGW DLL inside .NET).
 * The same line is forwarded to the FMI log callback, which the importer
 * writes through the SIL Kit logger.
 */

#include "fmu3_cs.h"

#include "fmi3Functions.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <io.h>
#endif

#define FMU_MAX_CATEGORIES 16

static char* fmu_strdup(const char* text) {
    size_t bytes;
    char* copy;
    if (text == NULL) {
        return NULL;
    }
    bytes = strlen(text) + 1;
    copy = (char*)malloc(bytes);
    if (copy != NULL) {
        memcpy(copy, text, bytes);
    }
    return copy;
}

static void fmu_free_categories(FmuInstance* instance) {
    size_t i;
    for (i = 0; i < instance->nCategories; i++) {
        free(instance->categories[i]);
        instance->categories[i] = NULL;
    }
    instance->nCategories = 0;
}

static int fmu_category_enabled(const FmuInstance* instance, const char* category) {
    size_t i;
    if (instance == NULL || !instance->loggingOn || instance->logMessage == NULL) {
        return 0;
    }
    /* nCategories == 0 means every category, per the FMI spec. */
    if (instance->nCategories == 0) {
        return 1;
    }
    for (i = 0; i < instance->nCategories; i++) {
        if (strcmp(instance->categories[i], category) == 0) {
            return 1;
        }
    }
    return 0;
}

static void fmu_log(FmuInstance* instance,
                    fmi3Status status,
                    const char* category,
                    const char* message) {
    if (!fmu_category_enabled(instance, category)) {
        return;
    }
    instance->logMessage(instance->environment, status, category, message);
}

static void fmu_write_process_stdout(const char* line) {
#ifdef _WIN32
    HANDLE processStdout;
    HANDLE crtStdout;
    int fd;
    DWORD written = 0;
    DWORD length;

    processStdout = GetStdHandle(STD_OUTPUT_HANDLE);
    if (processStdout == NULL || processStdout == INVALID_HANDLE_VALUE) {
        return;
    }
    fd = _fileno(stdout);
    crtStdout = (fd >= 0) ? (HANDLE)_get_osfhandle(fd) : INVALID_HANDLE_VALUE;
    if (crtStdout == processStdout) {
        return;
    }
    length = (DWORD)strlen(line);
    WriteFile(processStdout, line, length, &written, NULL);
    WriteFile(processStdout, "\r\n", 2, &written, NULL);
#else
    (void)line;
#endif
}

void fmu_printf(FmuInstance* instance, const char* fmt, ...) {
    char line[512];
    va_list args;

    va_start(args, fmt);
    vsnprintf(line, sizeof line, fmt, args);
    va_end(args);
    line[sizeof line - 1] = '\0';

    printf("%s\n", line);
    fflush(stdout);
    fmu_write_process_stdout(line);
    fmu_log(instance, fmi3OK, "logEvents", line);
}

static FmuInstance* fmu_cast(fmi3Instance instance) {
    return (FmuInstance*)instance;
}

static int fmu_ok(fmi3Instance instance) {
    return instance != NULL;
}

/* ---- version and logging ------------------------------------------------ */

FMI3_Export const char* fmi3GetVersion(void) {
    return fmi3Version;
}

FMI3_Export fmi3Status fmi3SetDebugLogging(fmi3Instance instance,
                                           fmi3Boolean loggingOn,
                                           size_t nCategories,
                                           const fmi3String categories[]) {
    FmuInstance* inst = fmu_cast(instance);
    size_t i;
    size_t count;
    if (!fmu_ok(instance)) {
        return fmi3Error;
    }
    fmu_free_categories(inst);
    inst->loggingOn = loggingOn;
    if (!loggingOn || nCategories == 0 || categories == NULL) {
        return fmi3OK;
    }
    count = nCategories;
    if (count > FMU_MAX_CATEGORIES) {
        count = FMU_MAX_CATEGORIES;
    }
    for (i = 0; i < count; i++) {
        inst->categories[i] = fmu_strdup(categories[i] != NULL ? categories[i] : "");
        if (inst->categories[i] == NULL) {
            fmu_free_categories(inst);
            return fmi3Error;
        }
    }
    inst->nCategories = count;
    return fmi3OK;
}

/* ---- lifecycle ---------------------------------------------------------- */

FMI3_Export fmi3Instance fmi3InstantiateCoSimulation(
    fmi3String instanceName,
    fmi3String instantiationToken,
    fmi3String resourcePath,
    fmi3Boolean visible,
    fmi3Boolean loggingOn,
    fmi3Boolean eventModeUsed,
    fmi3Boolean earlyReturnAllowed,
    const fmi3ValueReference requiredIntermediateVariables[],
    size_t nRequiredIntermediateVariables,
    fmi3InstanceEnvironment instanceEnvironment,
    fmi3LogMessageCallback logMessage,
    fmi3IntermediateUpdateCallback intermediateUpdate) {
    FmuInstance* inst;

    (void)resourcePath;
    (void)visible;
    (void)earlyReturnAllowed;
    (void)requiredIntermediateVariables;
    (void)intermediateUpdate;

    if (eventModeUsed || nRequiredIntermediateVariables != 0) {
        if (logMessage != NULL) {
            logMessage(instanceEnvironment,
                       fmi3Error,
                       "logStatusError",
                       "This FMU has no event mode and no intermediate update.");
        }
        return NULL;
    }
    if (instantiationToken == NULL ||
        strcmp(instantiationToken, g_fmu_model.instantiationToken) != 0) {
        if (logMessage != NULL) {
            logMessage(instanceEnvironment,
                       fmi3Error,
                       "logStatusError",
                       "instantiationToken does not match this FMU.");
        }
        return NULL;
    }

    inst = (FmuInstance*)calloc(1, sizeof(FmuInstance));
    if (inst == NULL) {
        return NULL;
    }
    inst->instanceName = fmu_strdup(instanceName != NULL ? instanceName : g_fmu_model.modelName);
    if (inst->instanceName == NULL) {
        free(inst);
        return NULL;
    }
    inst->loggingOn = loggingOn;
    inst->logMessage = logMessage;
    inst->environment = instanceEnvironment;
    inst->state = FMU_STATE_INSTANTIATED;
    inst->model = &g_fmu_model;
    inst->model->reset(inst);

    /* Make printf visible immediately when the host redirects stdout. */
    setvbuf(stdout, NULL, _IONBF, 0);
    return inst;
}

FMI3_Export void fmi3FreeInstance(fmi3Instance instance) {
    FmuInstance* inst = fmu_cast(instance);
    if (inst == NULL) {
        return;
    }
    fmu_free_categories(inst);
    free(inst->instanceName);
    free(inst);
}

FMI3_Export fmi3Status fmi3EnterConfigurationMode(fmi3Instance instance) {
    FmuInstance* inst = fmu_cast(instance);
    if (!fmu_ok(instance) || inst->state != FMU_STATE_INSTANTIATED) {
        return fmi3Error;
    }
    inst->state = FMU_STATE_CONFIGURATION;
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3ExitConfigurationMode(fmi3Instance instance) {
    FmuInstance* inst = fmu_cast(instance);
    if (!fmu_ok(instance) || inst->state != FMU_STATE_CONFIGURATION) {
        return fmi3Error;
    }
    inst->state = FMU_STATE_INSTANTIATED;
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3EnterInitializationMode(fmi3Instance instance,
                                                   fmi3Boolean toleranceDefined,
                                                   fmi3Float64 tolerance,
                                                   fmi3Float64 startTime,
                                                   fmi3Boolean stopTimeDefined,
                                                   fmi3Float64 stopTime) {
    FmuInstance* inst = fmu_cast(instance);
    (void)toleranceDefined;
    (void)tolerance;
    (void)stopTimeDefined;
    (void)stopTime;
    if (!fmu_ok(instance) || inst->state != FMU_STATE_INSTANTIATED) {
        return fmi3Error;
    }
    inst->time = startTime;
    inst->state = FMU_STATE_INITIALIZATION;
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3ExitInitializationMode(fmi3Instance instance) {
    FmuInstance* inst = fmu_cast(instance);
    fmi3Status status;
    if (!fmu_ok(instance) || inst->state != FMU_STATE_INITIALIZATION) {
        return fmi3Error;
    }
    status = inst->model->exit_initialization(inst);
    if (status != fmi3OK) {
        inst->state = FMU_STATE_ERROR;
        return status;
    }
    /* hasEventMode is false, so initialization exits directly into step mode. */
    inst->state = FMU_STATE_STEP;
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3EnterEventMode(fmi3Instance instance) {
    (void)instance;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3EnterStepMode(fmi3Instance instance) {
    FmuInstance* inst = fmu_cast(instance);
    if (!fmu_ok(instance)) {
        return fmi3Error;
    }
    if (inst->state != FMU_STATE_INITIALIZATION && inst->state != FMU_STATE_STEP) {
        return fmi3Error;
    }
    inst->state = FMU_STATE_STEP;
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3DoStep(fmi3Instance instance,
                                  fmi3Float64 currentCommunicationPoint,
                                  fmi3Float64 communicationStepSize,
                                  fmi3Boolean noSetFMUStatePriorToCurrentPoint,
                                  fmi3Boolean* eventHandlingNeeded,
                                  fmi3Boolean* terminateSimulation,
                                  fmi3Boolean* earlyReturn,
                                  fmi3Float64* lastSuccessfulTime) {
    FmuInstance* inst = fmu_cast(instance);
    fmi3Status status;

    (void)noSetFMUStatePriorToCurrentPoint;

    if (!fmu_ok(instance) || inst->state != FMU_STATE_STEP ||
        eventHandlingNeeded == NULL || terminateSimulation == NULL ||
        earlyReturn == NULL || lastSuccessfulTime == NULL) {
        return fmi3Error;
    }

    *eventHandlingNeeded = fmi3False;
    *terminateSimulation = fmi3False;
    *earlyReturn = fmi3False;

    if (!(communicationStepSize > 0.0)) {
        *lastSuccessfulTime = currentCommunicationPoint;
        return fmi3Error;
    }

    status = inst->model->do_step(inst, currentCommunicationPoint, communicationStepSize);
    if (status != fmi3OK) {
        inst->state = FMU_STATE_ERROR;
        *lastSuccessfulTime = currentCommunicationPoint;
        return status;
    }
    inst->time = currentCommunicationPoint + communicationStepSize;
    *lastSuccessfulTime = inst->time;
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3UpdateDiscreteStates(fmi3Instance instance,
                                                fmi3Boolean* discreteStatesNeedUpdate,
                                                fmi3Boolean* terminateSimulation,
                                                fmi3Boolean* nominalsOfContinuousStatesChanged,
                                                fmi3Boolean* valuesOfContinuousStatesChanged,
                                                fmi3Boolean* nextEventTimeDefined,
                                                fmi3Float64* nextEventTime) {
    if (!fmu_ok(instance)) {
        return fmi3Error;
    }
    if (discreteStatesNeedUpdate != NULL) {
        *discreteStatesNeedUpdate = fmi3False;
    }
    if (terminateSimulation != NULL) {
        *terminateSimulation = fmi3False;
    }
    if (nominalsOfContinuousStatesChanged != NULL) {
        *nominalsOfContinuousStatesChanged = fmi3False;
    }
    if (valuesOfContinuousStatesChanged != NULL) {
        *valuesOfContinuousStatesChanged = fmi3False;
    }
    if (nextEventTimeDefined != NULL) {
        *nextEventTimeDefined = fmi3False;
    }
    if (nextEventTime != NULL) {
        *nextEventTime = 0.0;
    }
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3Terminate(fmi3Instance instance) {
    FmuInstance* inst = fmu_cast(instance);
    if (!fmu_ok(instance)) {
        return fmi3Error;
    }
    if (inst->state != FMU_STATE_STEP && inst->state != FMU_STATE_INITIALIZATION) {
        return fmi3Error;
    }
    inst->state = FMU_STATE_TERMINATED;
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3Reset(fmi3Instance instance) {
    FmuInstance* inst = fmu_cast(instance);
    if (!fmu_ok(instance)) {
        return fmi3Error;
    }
    inst->model->reset(inst);
    inst->time = 0.0;
    inst->state = FMU_STATE_INSTANTIATED;
    return fmi3OK;
}

/* Value reference 0 is the independent variable "time" on both FMUs. */

FMI3_Export fmi3Status fmi3GetFloat64(fmi3Instance instance,
                                      const fmi3ValueReference valueReferences[],
                                      size_t nValueReferences,
                                      fmi3Float64 values[],
                                      size_t nValues) {
    FmuInstance* inst = fmu_cast(instance);
    size_t i;
    if (!fmu_ok(instance) || nValueReferences != nValues ||
        (nValueReferences > 0 && (valueReferences == NULL || values == NULL))) {
        return fmi3Error;
    }
    for (i = 0; i < nValueReferences; i++) {
        if (valueReferences[i] != 0) {
            return fmi3Error;
        }
        values[i] = inst->time;
    }
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3SetFloat64(fmi3Instance instance,
                                      const fmi3ValueReference valueReferences[],
                                      size_t nValueReferences,
                                      const fmi3Float64 values[],
                                      size_t nValues) {
    FmuInstance* inst = fmu_cast(instance);
    size_t i;
    if (!fmu_ok(instance) || nValueReferences != nValues ||
        (nValueReferences > 0 && (valueReferences == NULL || values == NULL))) {
        return fmi3Error;
    }
    for (i = 0; i < nValueReferences; i++) {
        if (valueReferences[i] != 0 ||
            inst->state == FMU_STATE_TERMINATED ||
            inst->state == FMU_STATE_ERROR) {
            return fmi3Error;
        }
        inst->time = values[i];
    }
    return fmi3OK;
}

/* ---- Int32 values are owned by the model ------------------------------- */

FMI3_Export fmi3Status fmi3GetInt32(fmi3Instance instance,
                                    const fmi3ValueReference valueReferences[],
                                    size_t nValueReferences,
                                    fmi3Int32 values[],
                                    size_t nValues) {
    FmuInstance* inst = fmu_cast(instance);
    if (!fmu_ok(instance) || (nValueReferences > 0 && (valueReferences == NULL || values == NULL))) {
        return fmi3Error;
    }
    return inst->model->get_int32(inst, valueReferences, nValueReferences, values, nValues);
}

FMI3_Export fmi3Status fmi3SetInt32(fmi3Instance instance,
                                    const fmi3ValueReference valueReferences[],
                                    size_t nValueReferences,
                                    const fmi3Int32 values[],
                                    size_t nValues) {
    FmuInstance* inst = fmu_cast(instance);
    if (!fmu_ok(instance) || (nValueReferences > 0 && (valueReferences == NULL || values == NULL))) {
        return fmi3Error;
    }
    return inst->model->set_int32(inst, valueReferences, nValueReferences, values, nValues);
}

/* The importer resolves every scalar getter and setter, even for types
 * this model does not use. Those symbols exist and report an error. */

#define FMU_UNUSED_GET(fn, ctype)                                                          \
    FMI3_Export fmi3Status fn(fmi3Instance instance,                                       \
                              const fmi3ValueReference valueReferences[],                  \
                              size_t nValueReferences,                                     \
                              ctype values[],                                              \
                              size_t nValues) {                                            \
        (void)instance;                                                                    \
        (void)valueReferences;                                                             \
        (void)nValueReferences;                                                            \
        (void)values;                                                                      \
        (void)nValues;                                                                     \
        return fmi3Error;                                                                  \
    }

#define FMU_UNUSED_SET(fn, ctype)                                                          \
    FMI3_Export fmi3Status fn(fmi3Instance instance,                                       \
                              const fmi3ValueReference valueReferences[],                  \
                              size_t nValueReferences,                                     \
                              const ctype values[],                                        \
                              size_t nValues) {                                            \
        (void)instance;                                                                    \
        (void)valueReferences;                                                             \
        (void)nValueReferences;                                                            \
        (void)values;                                                                      \
        (void)nValues;                                                                     \
        return fmi3Error;                                                                  \
    }

FMU_UNUSED_GET(fmi3GetFloat32, fmi3Float32)
FMU_UNUSED_GET(fmi3GetInt8, fmi3Int8)
FMU_UNUSED_GET(fmi3GetUInt8, fmi3UInt8)
FMU_UNUSED_GET(fmi3GetInt16, fmi3Int16)
FMU_UNUSED_GET(fmi3GetUInt16, fmi3UInt16)
FMU_UNUSED_GET(fmi3GetUInt32, fmi3UInt32)
FMU_UNUSED_GET(fmi3GetInt64, fmi3Int64)
FMU_UNUSED_GET(fmi3GetUInt64, fmi3UInt64)
FMU_UNUSED_GET(fmi3GetBoolean, fmi3Boolean)
FMU_UNUSED_GET(fmi3GetString, fmi3String)

FMU_UNUSED_SET(fmi3SetFloat32, fmi3Float32)
FMU_UNUSED_SET(fmi3SetInt8, fmi3Int8)
FMU_UNUSED_SET(fmi3SetUInt8, fmi3UInt8)
FMU_UNUSED_SET(fmi3SetInt16, fmi3Int16)
FMU_UNUSED_SET(fmi3SetUInt16, fmi3UInt16)
FMU_UNUSED_SET(fmi3SetUInt32, fmi3UInt32)
FMU_UNUSED_SET(fmi3SetInt64, fmi3Int64)
FMU_UNUSED_SET(fmi3SetUInt64, fmi3UInt64)
FMU_UNUSED_SET(fmi3SetBoolean, fmi3Boolean)
FMU_UNUSED_SET(fmi3SetString, fmi3String)

FMI3_Export fmi3Status fmi3GetBinary(fmi3Instance instance,
                                     const fmi3ValueReference valueReferences[],
                                     size_t nValueReferences,
                                     size_t valueSizes[],
                                     fmi3Binary values[],
                                     size_t nValues) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)valueSizes;
    (void)values;
    (void)nValues;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3SetBinary(fmi3Instance instance,
                                     const fmi3ValueReference valueReferences[],
                                     size_t nValueReferences,
                                     const size_t valueSizes[],
                                     const fmi3Binary values[],
                                     size_t nValues) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)valueSizes;
    (void)values;
    (void)nValues;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetClock(fmi3Instance instance,
                                    const fmi3ValueReference valueReferences[],
                                    size_t nValueReferences,
                                    fmi3Clock values[]) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)values;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3SetClock(fmi3Instance instance,
                                    const fmi3ValueReference valueReferences[],
                                    size_t nValueReferences,
                                    const fmi3Clock values[]) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)values;
    return fmi3Error;
}

/*
 * Symbols below are part of the FMI 3.0 C API. fmpy (and other importers)
 * resolve every symbol even when the model description says the feature is
 * absent. Co-Simulation with no states, no events, and no clocks does not
 * call them. They return an error, except the "how many?" queries, which
 * answer zero.
 */

FMI3_Export fmi3Instance fmi3InstantiateModelExchange(
    fmi3String instanceName,
    fmi3String instantiationToken,
    fmi3String resourcePath,
    fmi3Boolean visible,
    fmi3Boolean loggingOn,
    fmi3InstanceEnvironment instanceEnvironment,
    fmi3LogMessageCallback logMessage) {
    (void)instanceName;
    (void)instantiationToken;
    (void)resourcePath;
    (void)visible;
    (void)loggingOn;
    (void)instanceEnvironment;
    (void)logMessage;
    return NULL;
}

FMI3_Export fmi3Instance fmi3InstantiateScheduledExecution(
    fmi3String instanceName,
    fmi3String instantiationToken,
    fmi3String resourcePath,
    fmi3Boolean visible,
    fmi3Boolean loggingOn,
    fmi3InstanceEnvironment instanceEnvironment,
    fmi3LogMessageCallback logMessage,
    fmi3ClockUpdateCallback clockUpdate,
    fmi3LockPreemptionCallback lockPreemption,
    fmi3UnlockPreemptionCallback unlockPreemption) {
    (void)instanceName;
    (void)instantiationToken;
    (void)resourcePath;
    (void)visible;
    (void)loggingOn;
    (void)instanceEnvironment;
    (void)logMessage;
    (void)clockUpdate;
    (void)lockPreemption;
    (void)unlockPreemption;
    return NULL;
}

FMI3_Export fmi3Status fmi3GetNumberOfVariableDependencies(fmi3Instance instance,
                                                           fmi3ValueReference valueReference,
                                                           size_t* nDependencies) {
    (void)instance;
    (void)valueReference;
    if (nDependencies != NULL) {
        *nDependencies = 0;
    }
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetVariableDependencies(fmi3Instance instance,
                                                   fmi3ValueReference dependent,
                                                   size_t elementIndicesOfDependent[],
                                                   fmi3ValueReference independents[],
                                                   size_t elementIndicesOfIndependents[],
                                                   fmi3DependencyKind dependencyKinds[],
                                                   size_t nDependencies) {
    (void)instance;
    (void)dependent;
    (void)elementIndicesOfDependent;
    (void)independents;
    (void)elementIndicesOfIndependents;
    (void)dependencyKinds;
    (void)nDependencies;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetFMUState(fmi3Instance instance, fmi3FMUState* FMUState) {
    (void)instance;
    (void)FMUState;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3SetFMUState(fmi3Instance instance, fmi3FMUState FMUState) {
    (void)instance;
    (void)FMUState;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3FreeFMUState(fmi3Instance instance, fmi3FMUState* FMUState) {
    (void)instance;
    (void)FMUState;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3SerializedFMUStateSize(fmi3Instance instance,
                                                  fmi3FMUState FMUState,
                                                  size_t* size) {
    (void)instance;
    (void)FMUState;
    (void)size;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3SerializeFMUState(fmi3Instance instance,
                                             fmi3FMUState FMUState,
                                             fmi3Byte serializedState[],
                                             size_t size) {
    (void)instance;
    (void)FMUState;
    (void)serializedState;
    (void)size;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3DeserializeFMUState(fmi3Instance instance,
                                               const fmi3Byte serializedState[],
                                               size_t size,
                                               fmi3FMUState* FMUState) {
    (void)instance;
    (void)serializedState;
    (void)size;
    (void)FMUState;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetDirectionalDerivative(fmi3Instance instance,
                                                    const fmi3ValueReference unknowns[],
                                                    size_t nUnknowns,
                                                    const fmi3ValueReference knowns[],
                                                    size_t nKnowns,
                                                    const fmi3Float64 seed[],
                                                    size_t nSeed,
                                                    fmi3Float64 sensitivity[],
                                                    size_t nSensitivity) {
    (void)instance;
    (void)unknowns;
    (void)nUnknowns;
    (void)knowns;
    (void)nKnowns;
    (void)seed;
    (void)nSeed;
    (void)sensitivity;
    (void)nSensitivity;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetAdjointDerivative(fmi3Instance instance,
                                                const fmi3ValueReference unknowns[],
                                                size_t nUnknowns,
                                                const fmi3ValueReference knowns[],
                                                size_t nKnowns,
                                                const fmi3Float64 seed[],
                                                size_t nSeed,
                                                fmi3Float64 sensitivity[],
                                                size_t nSensitivity) {
    (void)instance;
    (void)unknowns;
    (void)nUnknowns;
    (void)knowns;
    (void)nKnowns;
    (void)seed;
    (void)nSeed;
    (void)sensitivity;
    (void)nSensitivity;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetIntervalDecimal(fmi3Instance instance,
                                              const fmi3ValueReference valueReferences[],
                                              size_t nValueReferences,
                                              fmi3Float64 intervals[],
                                              fmi3IntervalQualifier qualifiers[]) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)intervals;
    (void)qualifiers;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetIntervalFraction(fmi3Instance instance,
                                               const fmi3ValueReference valueReferences[],
                                               size_t nValueReferences,
                                               fmi3UInt64 counters[],
                                               fmi3UInt64 resolutions[],
                                               fmi3IntervalQualifier qualifiers[]) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)counters;
    (void)resolutions;
    (void)qualifiers;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetShiftDecimal(fmi3Instance instance,
                                           const fmi3ValueReference valueReferences[],
                                           size_t nValueReferences,
                                           fmi3Float64 shifts[]) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)shifts;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetShiftFraction(fmi3Instance instance,
                                            const fmi3ValueReference valueReferences[],
                                            size_t nValueReferences,
                                            fmi3UInt64 counters[],
                                            fmi3UInt64 resolutions[]) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)counters;
    (void)resolutions;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3SetIntervalDecimal(fmi3Instance instance,
                                              const fmi3ValueReference valueReferences[],
                                              size_t nValueReferences,
                                              const fmi3Float64 intervals[]) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)intervals;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3SetIntervalFraction(fmi3Instance instance,
                                               const fmi3ValueReference valueReferences[],
                                               size_t nValueReferences,
                                               const fmi3UInt64 counters[],
                                               const fmi3UInt64 resolutions[]) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)counters;
    (void)resolutions;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3SetShiftDecimal(fmi3Instance instance,
                                           const fmi3ValueReference valueReferences[],
                                           size_t nValueReferences,
                                           const fmi3Float64 shifts[]) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)shifts;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3SetShiftFraction(fmi3Instance instance,
                                            const fmi3ValueReference valueReferences[],
                                            size_t nValueReferences,
                                            const fmi3UInt64 counters[],
                                            const fmi3UInt64 resolutions[]) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)counters;
    (void)resolutions;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3EvaluateDiscreteStates(fmi3Instance instance) {
    (void)instance;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3EnterContinuousTimeMode(fmi3Instance instance) {
    (void)instance;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3CompletedIntegratorStep(fmi3Instance instance,
                                                   fmi3Boolean noSetFMUStatePriorToCurrentPoint,
                                                   fmi3Boolean* enterEventMode,
                                                   fmi3Boolean* terminateSimulation) {
    (void)instance;
    (void)noSetFMUStatePriorToCurrentPoint;
    (void)enterEventMode;
    (void)terminateSimulation;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3SetTime(fmi3Instance instance, fmi3Float64 time) {
    FmuInstance* inst = fmu_cast(instance);
    if (!fmu_ok(instance)) {
        return fmi3Error;
    }
    inst->time = time;
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3SetContinuousStates(fmi3Instance instance,
                                               const fmi3Float64 continuousStates[],
                                               size_t nContinuousStates) {
    (void)instance;
    (void)continuousStates;
    (void)nContinuousStates;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetContinuousStateDerivatives(fmi3Instance instance,
                                                         fmi3Float64 derivatives[],
                                                         size_t nContinuousStates) {
    (void)instance;
    (void)derivatives;
    (void)nContinuousStates;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetEventIndicators(fmi3Instance instance,
                                              fmi3Float64 eventIndicators[],
                                              size_t nEventIndicators) {
    (void)instance;
    (void)eventIndicators;
    (void)nEventIndicators;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetContinuousStates(fmi3Instance instance,
                                               fmi3Float64 continuousStates[],
                                               size_t nContinuousStates) {
    (void)instance;
    (void)continuousStates;
    (void)nContinuousStates;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetNominalsOfContinuousStates(fmi3Instance instance,
                                                         fmi3Float64 nominals[],
                                                         size_t nContinuousStates) {
    (void)instance;
    (void)nominals;
    (void)nContinuousStates;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3GetNumberOfEventIndicators(fmi3Instance instance,
                                                      size_t* nEventIndicators) {
    (void)instance;
    if (nEventIndicators == NULL) {
        return fmi3Error;
    }
    *nEventIndicators = 0;
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3GetNumberOfContinuousStates(fmi3Instance instance,
                                                       size_t* nContinuousStates) {
    (void)instance;
    if (nContinuousStates == NULL) {
        return fmi3Error;
    }
    *nContinuousStates = 0;
    return fmi3OK;
}

FMI3_Export fmi3Status fmi3GetOutputDerivatives(fmi3Instance instance,
                                                const fmi3ValueReference valueReferences[],
                                                size_t nValueReferences,
                                                const fmi3Int32 orders[],
                                                fmi3Float64 values[],
                                                size_t nValues) {
    (void)instance;
    (void)valueReferences;
    (void)nValueReferences;
    (void)orders;
    (void)values;
    (void)nValues;
    return fmi3Error;
}

FMI3_Export fmi3Status fmi3ActivateModelPartition(fmi3Instance instance,
                                                  fmi3ValueReference clockReference,
                                                  fmi3Float64 activationTime) {
    (void)instance;
    (void)clockReference;
    (void)activationTime;
    return fmi3Error;
}
