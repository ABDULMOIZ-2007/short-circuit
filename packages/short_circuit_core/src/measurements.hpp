#pragma once

// A source is both a circuit component and a waveform generator (Labs 07, 08, 10).
class Waveform
{
public:
    virtual double signal(const Stamp& step) const = 0;
    virtual ~Waveform() = default;
};

// Labs 02-06. One reading carries the voltage and current at the same instant.
class Sample
{
    double volts, amps;

public:
    Sample() : Sample(0, 0) {}

    Sample(double v, double i) : volts(v), amps(i) {}

    double voltage() const
    {
        return volts;
    }

    double current() const
    {
        return amps;
    }

    Sample operator+(const Sample& other) const
    {
        return Sample(volts + other.volts, amps + other.amps);
    }

    Sample operator*(double weight) const
    {
        return Sample(volts * weight, amps * weight);
    }

    static Sample squared(const Sample& value)
    {
        return Sample(value.volts * value.volts, value.amps * value.amps);
    }
};

// Lab 09. The meter owns its accumulated reading. Each completed waveform
// shares an endpoint with the next one, so endpoints get half the weight.
class RmsMeter
{
    Sample sum;
    double totalWeight = 0;

public:
    static constexpr double endpointWeight = 0.5;

    void add(const Sample& reading, double weight)
    {
        sum = sum + Sample::squared(reading) * weight;
        totalWeight += weight;
    }

    void add(double v, double i, double weight)
    {
        add(Sample(v, i), weight);
    }

    Sample read() const
    {
        if (totalWeight <= 0)
            throw std::runtime_error("No signal samples.");
        return Sample(std::sqrt(sum.voltage() / totalWeight),
                      std::sqrt(sum.current() / totalWeight));
    }
};
