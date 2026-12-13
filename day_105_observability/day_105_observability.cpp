#include <algorithm>
#include <chrono>
#include <cmath>
#include <ctime>
#include <iomanip>
#include <iostream>
#include <map>
#include <memory>
#include <numeric>
#include <optional>
#include <random>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

class ObservabilityError : public runtime_error {
public:
    explicit ObservabilityError(const string& message)
        : runtime_error(message) {}
};

class ValidationError : public ObservabilityError {
public:
    explicit ValidationError(const string& message)
        : ObservabilityError(message) {}
};

using Labels = map<string, string>;

string validateName(const string& name) {
    if (name.empty() || name.find_first_not_of(" \t\n") == string::npos) {
        throw ValidationError("Name cannot be empty.");
    }

    if (name.size() > 128) {
        throw ValidationError("Name exceeds 128 characters.");
    }

    return name;
}

double validateValue(double value) {
    if (!isfinite(value)) {
        throw ValidationError("Metric value must be finite.");
    }

    return value;
}

string currentTimestamp() {
    using namespace chrono;

    auto now = system_clock::now();
    time_t current = system_clock::to_time_t(now);

    tm utc{};

#ifdef _WIN32
    gmtime_s(&utc, &current);
#else
    gmtime_r(&current, &utc);
#endif

    ostringstream output;

    output << put_time(&utc, "%Y-%m-%dT%H:%M:%S") << "Z";

    return output.str();
}

string generateId(size_t length = 16) {
    static mt19937_64 generator(random_device{}());

    static const string characters =
        "0123456789abcdef";

    string result;

    for (size_t i = 0; i < length; ++i) {
        result += characters[
            generator() % characters.size()
        ];
    }

    return result;
}

struct LogRecord {
    string timestamp;
    string level;
    string message;
    string service;
    Labels attributes;
};

class StructuredLogger {
private:
    vector<LogRecord> records;

    const vector<string> levels = {
        "DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"
    };

public:
    explicit StructuredLogger(const string& service) {
        validateName(service);
        this->service = service;
    }

    string service;

    void log(
        string level,
        const string& message,
        const Labels& attributes = {}
    ) {
        transform(
            level.begin(),
            level.end(),
            level.begin(),
            ::toupper
        );

        if (find(levels.begin(), levels.end(), level) == levels.end()) {
            throw ValidationError("Invalid log level.");
        }

        if (message.empty() || message.size() > 10000) {
            throw ValidationError("Invalid log message.");
        }

        if (attributes.size() > 50) {
            throw ValidationError("Too many log attributes.");
        }

        records.push_back({
            currentTimestamp(),
            level,
            message,
            service,
            attributes
        });
    }

    vector<LogRecord> query(
        const optional<string>& level = nullopt
    ) const {
        if (!level.has_value()) {
            return records;
        }

        string requested = *level;

        transform(
            requested.begin(),
            requested.end(),
            requested.begin(),
            ::toupper
        );

        if (find(levels.begin(), levels.end(), requested) == levels.end()) {
            throw ValidationError("Invalid query level.");
        }

        vector<LogRecord> result;

        copy_if(
            records.begin(),
            records.end(),
            back_inserter(result),
            [&](const LogRecord& record) {
                return record.level == requested;
            }
        );

        return result;
    }
};

enum class MetricType {
    COUNTER,
    GAUGE,
    HISTOGRAM
};

string metricTypeName(MetricType type) {
    switch (type) {
        case MetricType::COUNTER: return "counter";
        case MetricType::GAUGE: return "gauge";
        case MetricType::HISTOGRAM: return "histogram";
    }

    throw ValidationError("Unknown metric type.");
}

struct Metric {
    string name;
    MetricType type;
    double value = 0.0;
    Labels labels;
    vector<double> observations;
    long long updatedAt = 0;
};

class MetricsRegistry {
private:
    map<string, Metric> metrics;

    static long long timestamp() {
        using namespace chrono;

        return duration_cast<milliseconds>(
            system_clock::now().time_since_epoch()
        ).count();
    }

    string makeKey(
        const string& name,
        MetricType type,
        const Labels& labels
    ) const {
        ostringstream output;

        output << name << "|" << metricTypeName(type);

        for (const auto& [key, value] : labels) {
            output << "|" << key << "=" << value;
        }

        return output.str();
    }

    Metric& getMetric(
        const string& name,
        MetricType type,
        const Labels& labels
    ) {
        validateName(name);

        if (labels.size() > 20) {
            throw ValidationError("Too many metric labels.");
        }

        string key = makeKey(name, type, labels);

        auto [iterator, inserted] = metrics.try_emplace(
            key,
            Metric{name, type, 0.0, labels, {}, timestamp()}
        );

        return iterator->second;
    }

public:
    void increment(
        const string& name,
        double amount = 1.0,
        const Labels& labels = {}
    ) {
        validateValue(amount);

        if (amount < 0) {
            throw ValidationError("Counter increment cannot be negative.");
        }

        auto& metric = getMetric(name, MetricType::COUNTER, labels);

        metric.value += amount;
        metric.updatedAt = timestamp();
    }

    void setGauge(
        const string& name,
        double value,
        const Labels& labels = {}
    ) {
        validateValue(value);

        auto& metric = getMetric(name, MetricType::GAUGE, labels);

        metric.value = value;
        metric.updatedAt = timestamp();
    }

    void observe(
        const string& name,
        double value,
        const Labels& labels = {}
    ) {
        validateValue(value);

        auto& metric = getMetric(name, MetricType::HISTOGRAM, labels);

        metric.observations.push_back(value);
        metric.value = static_cast<double>(
            metric.observations.size()
        );

        metric.updatedAt = timestamp();
    }

    const map<string, Metric>& snapshot() const {
        return metrics;
    }
};

struct Span {
    string spanId;
    string traceId;
    string operation;
    optional<string> parentSpanId;
    chrono::steady_clock::time_point startTime;
    optional<chrono::steady_clock::time_point> endTime;
    string status = "IN_PROGRESS";
    Labels attributes;

    optional<double> durationMs() const {
        if (!endTime.has_value()) {
            return nullopt;
        }

        return chrono::duration<double, milli>(
            *endTime - startTime
        ).count();
    }
};

class Tracer {
private:
    map<string, Span> spans;

public:
    Span& startSpan(
        const string& operation,
        optional<string> traceId = nullopt,
        optional<string> parentSpanId = nullopt,
        const Labels& attributes = {}
    ) {
        validateName(operation);

        if (parentSpanId.has_value()) {
            auto parent = spans.find(*parentSpanId);

            if (parent == spans.end()) {
                throw ValidationError("Parent span does not exist.");
            }

            if (
                traceId.has_value() &&
                *traceId != parent->second.traceId
            ) {
                throw ValidationError("Trace ID mismatch.");
            }

            traceId = parent->second.traceId;
        }

        Span span{
            generateId(),
            traceId.value_or(generateId(32)),
            operation,
            parentSpanId,
            chrono::steady_clock::now(),
            nullopt,
            "IN_PROGRESS",
            attributes
        };

        auto [iterator, inserted] = spans.emplace(
            span.spanId,
            move(span)
        );

        return iterator->second;
    }

    void endSpan(
        const string& spanId,
        const string& status = "OK"
    ) {
        if (status != "OK" && status != "ERROR") {
            throw ValidationError("Invalid span status.");
        }

        auto iterator = spans.find(spanId);

        if (iterator == spans.end()) {
            throw ValidationError("Span does not exist.");
        }

        if (iterator->second.endTime.has_value()) {
            throw ObservabilityError("Span already ended.");
        }

        iterator->second.endTime = chrono::steady_clock::now();
        iterator->second.status = status;
    }

    vector<Span> getTrace(const string& traceId) const {
        vector<Span> result;

        for (const auto& [id, span] : spans) {
            if (span.traceId == traceId) {
                result.push_back(span);
            }
        }

        sort(
            result.begin(),
            result.end(),
            [](const Span& a, const Span& b) {
                return a.startTime < b.startTime;
            }
        );

        return result;
    }

    const map<string, Span>& snapshot() const {
        return spans;
    }
};

class TelemetryCollector {
public:
    StructuredLogger logger;
    MetricsRegistry metrics;
    Tracer tracer;

    TelemetryCollector()
        : logger("observability-demo") {}
};

int main() {
    try {
        TelemetryCollector collector;

        collector.logger.log(
            "INFO",
            "Application started",
            {{"environment", "development"}}
        );

        collector.logger.log(
            "WARNING",
            "High response latency detected",
            {{"endpoint", "/api/orders"}}
        );

        collector.metrics.increment(
            "http_requests_total",
            1,
            {{"method", "GET"}, {"status", "200"}}
        );

        collector.metrics.increment(
            "http_requests_total",
            1,
            {{"method", "POST"}, {"status", "500"}}
        );

        collector.metrics.setGauge("active_connections", 12);

        for (double latency : {120, 150, 180, 220, 300}) {
            collector.metrics.observe(
                "request_duration_ms",
                latency
            );
        }

        auto& root = collector.tracer.startSpan("handle_request");

        auto& child = collector.tracer.startSpan(
            "database_query",
            nullopt,
            root.spanId
        );

        string childId = child.spanId;
        string rootId = root.spanId;

        collector.tracer.endSpan(childId);
        collector.tracer.endSpan(rootId);

        cout << "OBSERVABILITY REPORT\n";
        cout << "====================\n\n";

        cout << "LOGS\n";

        for (const auto& record : collector.logger.query()) {
            cout << record.timestamp
                 << " [" << record.level << "] "
                 << record.service << ": "
                 << record.message << '\n';
        }

        cout << "\nMETRICS\n";

        for (const auto& [key, metric] : collector.metrics.snapshot()) {
            cout << metric.name
                 << " [" << metricTypeName(metric.type) << "] = "
                 << metric.value;

            if (metric.type == MetricType::HISTOGRAM) {
                const auto& values = metric.observations;

                if (!values.empty()) {
                    double sum = accumulate(
                        values.begin(),
                        values.end(),
                        0.0
                    );

                    auto [minimum, maximum] = minmax_element(
                        values.begin(),
                        values.end()
                    );

                    cout << ", count=" << values.size()
                         << ", average=" << sum / values.size()
                         << ", min=" << *minimum
                         << ", max=" << *maximum;
                }
            }

            cout << '\n';
        }

        cout << "\nTRACES\n";

        for (const auto& [id, span] : collector.tracer.snapshot()) {
            cout << span.operation
                 << " | trace=" << span.traceId
                 << " | span=" << span.spanId
                 << " | status=" << span.status;

            auto duration = span.durationMs();

            if (duration.has_value()) {
                cout << " | duration_ms=" << *duration;
            }

            cout << '\n';
        }

        return 0;

    } catch (const exception& error) {
        cerr << "Observability error: "
             << error.what() << '\n';

        return 1;
    }
}
