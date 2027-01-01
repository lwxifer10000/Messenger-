#include "bounded_result.hpp"
#include <cassert>
#include <chrono>
#include <iostream>
#include <memory>
#include <thread>
#include <vector>
using namespace std::chrono_literals;
using messenger::lokinet_lab::BoundedResult;
int main() {
    {
        auto state=std::make_shared<BoundedResult<bool>>(); auto future=state->future();
        assert(future.wait_for(5ms)==std::future_status::timeout);
        assert(state->finish(false)); assert(!future.get());
        assert(!state->finish(true)); // a delayed path callback is inert
    }
    {
        auto shared=std::make_shared<BoundedResult<bool>>(); auto future=shared->future();
        std::thread callback([shared]{std::this_thread::sleep_for(20ms); assert(!shared->finish(true));});
        assert(future.wait_for(1ms)==std::future_status::timeout);
        assert(shared->finish(false)); shared.reset();
        assert(!future.get()); callback.join();
    }
    for (int repeat=0;repeat<50;++repeat) {
        auto state=std::make_shared<BoundedResult<int>>(); auto future=state->future();
        std::atomic<int> winners{0}; std::vector<std::thread> contenders;
        for (int i=0;i<4;++i) contenders.emplace_back([&,i]{if(state->finish(i)) ++winners;});
        for(auto& thread:contenders) thread.join();
        assert(winners==1); const auto result=future.get(); assert(result>=0&&result<4);
    }
    std::cout << "PASS: absent, late and duplicate native path callbacks are bounded and single-completion\n";
}
