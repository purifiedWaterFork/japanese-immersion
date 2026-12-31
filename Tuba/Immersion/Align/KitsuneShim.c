#include "KitsuneShim.h"

#include <onnxruntime/onnxruntime_c_api.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct KitsuneSession {
    const OrtApi *api;
    OrtEnv *env;
    OrtSession *session;
    OrtMemoryInfo *memory;
};

static int failed(const OrtApi *api, OrtStatus *status, char *error, int error_size) {
    if (status == NULL) return 0;
    if (error != NULL && error_size > 0) snprintf(error, (size_t)error_size, "%s", api->GetErrorMessage(status));
    api->ReleaseStatus(status);
    return 1;
}

void kitsune_close(KitsuneSession *s) {
    if (s == NULL) return;
    if (s->session) s->api->ReleaseSession(s->session);
    if (s->memory) s->api->ReleaseMemoryInfo(s->memory);
    if (s->env) s->api->ReleaseEnv(s->env);
    free(s);
}

KitsuneSession *kitsune_open(const char *model_path, int threads, char *error, int error_size) {
    const OrtApi *api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (api == NULL) return NULL;
    KitsuneSession *s = calloc(1, sizeof(*s));
    if (s == NULL) return NULL;
    s->api = api;
    OrtSessionOptions *options = NULL;
    int bad = failed(api, api->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "kitsune", &s->env), error, error_size)
        || failed(api, api->CreateSessionOptions(&options), error, error_size)
        || failed(api, api->SetIntraOpNumThreads(options, threads), error, error_size)
        || failed(api, api->SetSessionGraphOptimizationLevel(options, ORT_ENABLE_ALL), error, error_size)
        || failed(api, api->CreateSession(s->env, model_path, options, &s->session), error, error_size)
        || failed(api, api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &s->memory), error, error_size);
    if (options) api->ReleaseSessionOptions(options);
    if (bad) {
        kitsune_close(s);
        return NULL;
    }
    return s;
}

int kitsune_run(KitsuneSession *s, float *features, int frames, int valid,
                int64_t *ids, int capacity, char *error, int error_size) {
    const OrtApi *api = s->api;
    int64_t feature_shape[3] = {1, 80, frames};
    int64_t length_shape[1] = {1};
    int64_t length = valid;
    OrtValue *inputs[2] = {NULL, NULL};
    OrtValue *outputs[2] = {NULL, NULL};
    OrtTensorTypeAndShapeInfo *info = NULL;
    const char *input_names[2] = {"features", "lengths"};
    const char *output_names[2] = {"ids", "out_lengths"};
    int count = -1;
    int64_t shape[2] = {0, 0};
    void *id_data = NULL, *length_data = NULL;
    size_t dimensions = 0;

    if (failed(api, api->CreateTensorWithDataAsOrtValue(s->memory, features, (size_t)80 * frames * sizeof(float),
               feature_shape, 3, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &inputs[0]), error, error_size)) goto done;
    if (failed(api, api->CreateTensorWithDataAsOrtValue(s->memory, &length, sizeof(length),
               length_shape, 1, ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64, &inputs[1]), error, error_size)) goto done;
    if (failed(api, api->Run(s->session, NULL, input_names, (const OrtValue *const *)inputs, 2,
               output_names, 2, outputs), error, error_size)) goto done;
    if (failed(api, api->GetTensorTypeAndShape(outputs[0], &info), error, error_size)) goto done;
    if (failed(api, api->GetDimensionsCount(info, &dimensions), error, error_size) || dimensions != 2) goto done;
    if (failed(api, api->GetDimensions(info, shape, 2), error, error_size)) goto done;
    if (failed(api, api->GetTensorMutableData(outputs[0], &id_data), error, error_size)) goto done;
    if (failed(api, api->GetTensorMutableData(outputs[1], &length_data), error, error_size)) goto done;

    int64_t n = *(int64_t *)length_data;
    if (n > shape[1]) n = shape[1];
    if (n > capacity) n = capacity;
    if (n < 0) n = 0;
    memcpy(ids, id_data, (size_t)n * sizeof(int64_t));
    count = (int)n;

done:
    if (info) api->ReleaseTensorTypeAndShapeInfo(info);
    for (int i = 0; i < 2; i++) {
        if (inputs[i]) api->ReleaseValue(inputs[i]);
        if (outputs[i]) api->ReleaseValue(outputs[i]);
    }
    return count;
}
