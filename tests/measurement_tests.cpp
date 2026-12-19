#include "engine.hpp"
#include <type_traits>
#include <iostream>
using namespace sc;

static_assert(std::is_abstract_v<Component>);
static_assert(std::is_base_of_v<Waveform, VoltageSource>);
static_assert(std::is_base_of_v<Component, VoltageSource>);
static_assert(std::has_virtual_destructor_v<Component>);

int main()
{
    RmsMeter meter;
    try
    {
        meter.read();
        return 1;
    }
    catch (const std::runtime_error& error)
    {
        std::cout << "Empty meter check passed. " << error.what() << '\n';
    }

    // Two ways to add a sample. The signs alternate, while RMS stays positive.
    meter.add(Sample(3, -0.02), 1);
    meter.add(-3, 0.02, 1);
    const Sample rms = meter.read();
    if (std::abs(rms.voltage() - 3) > 1e-10 || std::abs(rms.current() - 0.02) > 1e-10)
        return 2;

    VoltageSource sine("V1", "Input", 5, 1000);
    const Component& part = sine;
    const Waveform& wave = sine;
    if (part.frequency() != 1000 || dynamic_cast<const Waveform*>(&part) != &wave)
        return 3;
    std::cout << "Measurement and inheritance checks passed.\n";
}
