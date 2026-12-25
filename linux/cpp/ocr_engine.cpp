#include "snipboard/cpp/ocr_engine.h"

#define ORT_API_MANUAL_INIT
#include <onnxruntime_cxx_api.h>

#include <algorithm>
#include <array>
#include <cstdlib>
#include <dlfcn.h>
#include <memory>
#include <stdexcept>
#include <string>

namespace snipboard {
namespace {

struct Model {
    Ort::Session session{nullptr};
    std::string input, output;
};
struct Engine {
    Ort::Env env{ORT_LOGGING_LEVEL_FATAL, "snipboard"};
    Model det, rec;
};
// Never freed: it lasts as long as the helper process.
Engine *g_engine = nullptr;

void init_api(const std::string &path) {
    static bool ready = false;
    if (ready) return;
    // Microsoft's build sends usage reports to Microsoft unless this is set before it loads. Nothing about what
    // SnipBoard reads may leave the computer.
    setenv("ORT_DISABLE_TELEMETRY", "1", 1);
    void *lib = dlopen(path.c_str(), RTLD_NOW | RTLD_LOCAL);
    if (!lib) {
        const char *why = dlerror();
        throw std::runtime_error(why ? why : "ONNX Runtime can't be opened");
    }
    using GetBase = const OrtApiBase *(*)();
    auto get = reinterpret_cast<GetBase>(dlsym(lib, "OrtGetApiBase"));
    const OrtApi *api = get ? get()->GetApi(ORT_API_VERSION) : nullptr;
    if (!api) throw std::runtime_error("this isn't the ONNX Runtime SnipBoard was built with");
    Ort::InitApi(api);
    ready = true;
}

Model load(Ort::Env &env, const std::string &path, int threads) {
    Ort::SessionOptions o;
    if (threads > 0) o.SetIntraOpNumThreads(threads);
    o.SetGraphOptimizationLevel(ORT_ENABLE_ALL);
    // No memory kept between readings, and no threads spinning while they wait.
    o.DisableCpuMemArena();
    o.AddConfigEntry("session.intra_op.allow_spinning", "0");
    Model m;
    m.session = Ort::Session(env, path.c_str(), o);
    Ort::AllocatorWithDefaultOptions a;
    m.input = m.session.GetInputNameAllocated(0, a).get();
    m.output = m.session.GetOutputNameAllocated(0, a).get();
    return m;
}

Ort::Value run(Model &m, rust::Slice<const float> data, std::array<std::int64_t, 4> shape) {
    if (static_cast<std::int64_t>(data.size()) != shape[0] * shape[1] * shape[2] * shape[3])
        throw std::runtime_error("wrong picture size");
    auto mem = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    Ort::Value in = Ort::Value::CreateTensor<float>(mem, const_cast<float *>(data.data()), data.size(), shape.data(), shape.size());
    const char *ins[] = {m.input.c_str()};
    const char *outs[] = {m.output.c_str()};
    auto out = m.session.Run(Ort::RunOptions{nullptr}, ins, &in, 1, outs, 1);
    return std::move(out.front());
}

} // namespace

void ocr_open(rust::Str library, rust::Str det_path, rust::Str rec_path) {
    if (g_engine) return;
    init_api(std::string(library));
    auto e = std::make_unique<Engine>();
    // Finding uses every processor core; reading one, because several pieces are read at once.
    e->det = load(e->env, std::string(det_path), 0);
    e->rec = load(e->env, std::string(rec_path), 1);
    g_engine = e.release();
}

rust::Vec<float> ocr_detect(rust::Slice<const float> data, std::int32_t h, std::int32_t w) {
    if (!g_engine) throw std::runtime_error("the models aren't loaded");
    Ort::Value out = run(g_engine->det, data, {1, 3, h, w});
    const std::size_t n = out.GetTensorTypeAndShapeInfo().GetElementCount();
    if (n != static_cast<std::size_t>(h) * static_cast<std::size_t>(w)) throw std::runtime_error("unexpected detector output");
    const float *p = out.GetTensorData<float>();
    rust::Vec<float> v;
    v.reserve(n);
    for (std::size_t i = 0; i < n; ++i) v.push_back(p[i]);
    return v;
}

std::int32_t ocr_read(rust::Slice<const float> data, std::int32_t n, std::int32_t w, rust::Slice<const std::int32_t> plain,
                      rust::Vec<std::int32_t> &ids, rust::Vec<float> &probs, rust::Vec<float> &plains) {
    if (!g_engine) throw std::runtime_error("the models aren't loaded");
    Ort::Value out = run(g_engine->rec, data, {n, 3, 48, w});
    const auto shape = out.GetTensorTypeAndShapeInfo().GetShape();
    if (shape.size() != 3 || shape[0] != n) throw std::runtime_error("unexpected reader output");
    const float *p = out.GetTensorData<float>();
    const std::int64_t steps = shape[0] * shape[1], chars = shape[2];
    if (static_cast<std::int64_t>(plain.size()) != chars) return static_cast<std::int32_t>(chars);
    plains.reserve(static_cast<std::size_t>(steps));
    ids.reserve(static_cast<std::size_t>(steps));
    probs.reserve(static_cast<std::size_t>(steps));
    for (std::int64_t s = 0; s < steps; ++s, p += chars) {
        const float *best = std::max_element(p, p + chars);
        ids.push_back(static_cast<std::int32_t>(best - p));
        probs.push_back(*best);
        const std::int32_t other = plain[static_cast<std::size_t>(best - p)];
        plains.push_back(other > 0 && other < chars ? p[other] : 0.0f);
    }
    return static_cast<std::int32_t>(chars);
}

} // namespace snipboard
