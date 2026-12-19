#include <llama.h>
#include <memory>
#include <mutex>
#include <vector>
#include <string>
#include <cstring>

// Keep the mmap'ed model warm. Each request has a fresh, bounded context.
extern "C" __attribute__((visibility("default"))) int
sc_generate(const char* file, const char* prompt, char* out, int capacity)
{
    static std::mutex lock;
    std::lock_guard<std::mutex> guard(lock);
    static std::unique_ptr<llama_model, decltype(&llama_model_free)> model(
        nullptr, llama_model_free);
    try
    {
        if (!file[0])
        {
            model.reset();
            return 0;
        }
        if (!model)
        {
            static std::once_flag init;
            std::call_once(init, [] { llama_backend_init(); });
            model.reset(llama_model_load_from_file(file, llama_model_default_params()));
        }
        if (!model)
            return -1;
        auto vocab = llama_model_get_vocab(model.get());
        std::vector<llama_token> tokens(1536);
        int n = llama_tokenize(vocab, prompt, strlen(prompt), tokens.data(),
                               tokens.size(), false, true);
        if (n <= 0)
            return -2;
        auto opts = llama_context_default_params();
        opts.n_ctx = 2048;
        opts.n_batch = 1536;
        opts.n_threads = 4;
        opts.n_threads_batch = 4;
        std::unique_ptr<llama_context, decltype(&llama_free)> ctx(
            llama_init_from_model(model.get(), opts), llama_free);
        if (!ctx)
            return -3;
        std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> sampler(
            llama_sampler_init_greedy(), llama_sampler_free);
        if (!sampler)
            return -3;
        int used = 0;
        for (int i = 0; i < 180; i++)
        {
            if (llama_decode(ctx.get(), llama_batch_get_one(tokens.data(), n)))
                return -4;
            auto id = llama_sampler_sample(sampler.get(), ctx.get(), -1);
            if (llama_vocab_is_eog(vocab, id))
                return used;
            int len =
                llama_token_to_piece(vocab, id, out + used, capacity - used, 0, false);
            if (len < 0)
                return -5;
            used += len;
            tokens[0] = id;
            n = 1;
        }
        return -5;
    }
    catch (...)
    {
        return -6;
    }
}
