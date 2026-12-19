// Included inside namespace sc. No project is written during a review.
class AssistantReview
{
    static void checkPins(const Circuit& circuit)
    {
        std::set<std::string> connected;
        for (const auto& w : circuit.wires())
        {
            connected.insert(w.from);
            connected.insert(w.to);
        }
        for (const auto& part : circuit.components())
        {
            if (std::string(part->type()) == "potentiometer")
                continue;
            for (int i = 0; i < part->terminalCount(); ++i)
            {
                auto pin = part->id() + ":" + std::to_string(i);
                if (!connected.count(pin))
                    throw OpenTerminal(part->id(), pin + " has no wire.");
            }
        }
    }

public:
    static Json inspect(const Json& project)
    {
        Json report = Json::obj();
        try
        {
            Circuit circuit(project);
            checkPins(circuit);
            SimulationEngine engine;
            report["frame"] = engine.solve(circuit);
            report["valid"] = true;
        }
        catch (const CircuitFault& fault)
        {
            report["valid"] = false;
            report["exception"] = fault.name();
            report["part"] = fault.part();
            report["message"] = fault.what();
        }
        catch (const std::exception& error)
        {
            report["valid"] = false;
            report["exception"] = "Simulation error";
            report["message"] = error.what();
        }
        return report;
    }
};
