// Included inside namespace sc after the circuit solver.
class CircuitDesigner
{
    static double positive(double x)
    {
        if (!(x > 0 && x <= 1e12))
            throw std::runtime_error("Enter positive values within range.");
        return x;
    }

public:
    static Json design(const Json& q)
    {
        const auto mode = q.at("mode").text();
        const double v = positive(q.at("supply").num());
        Json values = Json::arr(), answer = Json::obj();
        if (mode == "parallel" || mode == "series")
        {
            auto targets = q.at("currents").array;
            if (targets.empty() || targets.size() > 12)
                throw std::runtime_error("Choose 1 to 12 branches.");
            for (auto& i : targets)
                values.push(positive(v / positive(i.num()) /
                                     (mode == "series" ? targets.size() : 1)));
        }
        else if (mode == "divider")
        {
            const double goal = positive(q.at("target").num());
            if (goal >= v)
                throw std::runtime_error("Output must be below the supply.");
            double best = 1e100, upper = 0, lower = 0;
            const int e24[] = {10, 11, 12, 13, 15, 16, 18, 20, 22, 24, 27, 30,
                               33, 36, 39, 43, 47, 51, 56, 62, 68, 75, 82, 91};
            std::vector<double> stock;
            for (int scale : {10, 100, 1000, 10000})
                for (int n : e24)
                    stock.push_back(n * scale);
            for (double a : stock)
                for (double b : stock)
                {
                    double error = std::abs(v * b / (a + b) - goal) / goal;
                    if (error < best - 1e-12 ||
                        (std::abs(error - best) < 1e-12 &&
                         std::abs(a + b - 10000) < std::abs(upper + lower - 10000)))
                    {
                        best = error;
                        upper = a;
                        lower = b;
                    }
                }
            answer["errorPercent"] = 100 * best;
            answer["output"] = v * lower / (upper + lower);
            values.push(upper);
            values.push(lower);
        }
        else if (mode == "led")
        {
            values.push(positive((v - positive(q.at("drop").num())) /
                                 positive(q.at("current").num())));
        }
        else if (mode == "rc")
        {
            values.push(positive(q.at("resistance").num()));
            values.push(positive(q.at("seconds").num() / q.at("resistance").num()));
        }
        else
            throw std::runtime_error("Unknown design type.");
        answer["values"] = values;
        return answer;
    }

    static Json tolerance(const Json& q)
    {
        auto original = q.at("project");
        double fraction = positive(q.at("fraction").num());
        if (fraction >= 1 || original.at("components").array.size() > 32)
            throw std::runtime_error("Use up to 32 parts and tolerance below 100%.");
        std::mt19937 rng(3241);
        std::uniform_real_distribution<double> variation(1 - fraction, 1 + fraction);
        Json readings = Json::arr();
        for (int n = 0; n < 1000; n++)
        {
            auto p = original;
            for (auto& part : p["components"].array)
                if (part.at("type").text() == "resistor")
                    part["value"] = part.at("value").num() * variation(rng);
            auto frame = SimulationEngine().solve(Circuit(p));
            auto& nodes = frame.at("nodeVoltages");
            readings.push(nodes.at(q.at("a").text()).num() -
                          nodes.at(q.at("b").text()).num());
        }
        return readings;
    }
};
