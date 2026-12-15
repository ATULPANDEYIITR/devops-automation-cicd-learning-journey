#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <iostream>
#include <map>
#include <mutex>
#include <regex>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

enum class MetricType {
    Counter,
    Gauge,
    Histogram
};

class Metric {
private:
    std::string name;
    std::string help;
    MetricType type;

    double value = 0.0;
    double sum = 0.0;
    std::uint64_t count = 0;

    mutable std::mutex mutex;

public:
    Metric(
        std::string metricName,
        MetricType metricType,
        std::string description
    ) : name(std::move(metricName)),
        help(std::move(description)),
        type(metricType) {

        static const std::regex validName(
            R"(^[a-zA-Z_:][a-zA-Z0-9_:]*$)"
        );

        if (!std::regex_match(name, validName)) {
            throw std::invalid_argument("Invalid metric name");
        }

        if (help.find('\n') != std::string::npos ||
            help.find('\r') != std::string::npos) {
            throw std::invalid_argument("Invalid help text");
        }
    }

    std::string getName() const {
        return name;
    }

    void increment(double amount = 1.0) {
        if (type != MetricType::Counter) {
            throw std::logic_error("Metric is not a counter");
        }

        if (!std::isfinite(amount) || amount < 0) {
            throw std::invalid_argument("Invalid counter increment");
        }

        std::lock_guard<std::mutex> lock(mutex);
        value += amount;
    }

    void set(double newValue) {
        if (type != MetricType::Gauge) {
            throw std::logic_error("Metric is not a gauge");
        }

        if (!std::isfinite(newValue)) {
            throw std::invalid_argument("Invalid gauge value");
        }

        std::lock_guard<std::mutex> lock(mutex);
        value = newValue;
    }

    void observe(double observation) {
        if (type != MetricType::Histogram) {
            throw std::logic_error("Metric is not a histogram");
        }

        if (!std::isfinite(observation) || observation < 0) {
            throw std::invalid_argument("Invalid observation");
        }

        std::lock_guard<std::mutex> lock(mutex);
        sum += observation;
        ++count;
    }

    std::string typeName() const {
        switch (type) {
            case MetricType::Counter:
                return "counter";
            case MetricType::Gauge:
                return "gauge";
            case MetricType::Histogram:
                return "histogram";
        }

        throw std::logic_error("Unknown metric type");
    }

    std::string exportMetric() const {
        std::lock_guard<std::mutex> lock(mutex);

        std::ostringstream output;

        if (type == MetricType::Histogram) {
            output << name << "_count " << count << "\n";
            output << name << "_sum " << sum << "\n";
        } else {
            output << name << " " << value << "\n";
        }

        return output.str();
    }

    std::string helpText() const {
        return help;
    }
};

class MetricsRegistry {
private:
    std::map<std::string, Metric*> metrics;
    mutable std::mutex mutex;

public:
    void registerMetric(Metric& metric) {
        std::lock_guard<std::mutex> lock(mutex);

        const auto result = metrics.emplace(
            metric.getName(),
            &metric
        );

        if (!result.second) {
            throw std::invalid_argument("Duplicate metric");
        }
    }

    std::string collect() const {
        std::lock_guard<std::mutex> lock(mutex);

        std::ostringstream output;

        for (const auto& entry : metrics) {
            const Metric& metric = *entry.second;

            output << "# HELP "
                   << metric.getName() << " "
                   << metric.helpText() << "\n";

            output << "# TYPE "
                   << metric.getName() << " "
                   << metric.typeName() << "\n";

            output << metric.exportMetric();
        }

        return output.str();
    }

    std::string query(const std::string& name) const {
        std::lock_guard<std::mutex> lock(mutex);

        auto iterator = metrics.find(name);

        if (iterator == metrics.end()) {
            throw std::invalid_argument("Metric not found");
        }

        return iterator->second->exportMetric();
    }
};

int main() {
    try {
        MetricsRegistry registry;

        Metric requests(
            "http_requests_total",
            MetricType::Counter,
            "Total HTTP requests"
        );

        Metric connections(
            "active_connections",
            MetricType::Gauge,
            "Currently active connections"
        );

        Metric duration(
            "request_duration_seconds",
            MetricType::Histogram,
            "Request duration observations"
        );

        registry.registerMetric(requests);
        registry.registerMetric(connections);
        registry.registerMetric(duration);

        requests.increment(10);
        connections.set(5);

        duration.observe(0.12);
        duration.observe(0.25);

        std::cout << "# Prometheus Metrics Export\n";
        std::cout << registry.collect();

        std::cout << "\n# Metric Query\n";
        std::cout << registry.query("http_requests_total");

    } catch (const std::exception& error) {
        std::cerr << "Error: " << error.what() << '\n';
        return 1;
    }

    return 0;
}
