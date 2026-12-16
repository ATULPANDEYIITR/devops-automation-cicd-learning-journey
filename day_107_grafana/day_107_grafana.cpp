#include <iostream>
#include <vector>
#include <string>
#include <unordered_map>
#include <stdexcept>
#include <iomanip>
#include <numeric>
#include <fstream>
#include <cmath>
#include <algorithm>

using namespace std;

/*
 * Grafana-Style Monitoring Dashboard
 *
 * Standard: C++17
 *
 * Features:
 * - Metric collection
 * - Dashboard aggregation
 * - Error-rate monitoring
 * - CPU and memory monitoring
 * - Threshold-based alerts
 * - JSON export
 */

struct Metric {

    string timestamp;
    string service;

    double responseTime;
    int statusCode;

    double cpuUsage;
    double memoryUsage;

    void validate() const {

        if (service.empty()) {
            throw invalid_argument("Service cannot be empty.");
        }

        if (!isfinite(responseTime) || responseTime < 0) {
            throw invalid_argument("Invalid response time.");
        }

        if (statusCode < 100 || statusCode > 599) {
            throw invalid_argument("Invalid HTTP status.");
        }

        if (!isfinite(cpuUsage) ||
            cpuUsage < 0 || cpuUsage > 100) {
            throw invalid_argument("Invalid CPU usage.");
        }

        if (!isfinite(memoryUsage) ||
            memoryUsage < 0 || memoryUsage > 100) {
            throw invalid_argument("Invalid memory usage.");
        }
    }
};

struct Alert {

    string metric;
    double value;
    double threshold;
    string severity;
    string message;
};

struct Dashboard {

    size_t totalRequests = 0;

    double averageResponseTime = 0;
    double errorRate = 0;
    double averageCPU = 0;
    double averageMemory = 0;
};

class MonitoringSystem {

private:

    vector<Metric> metrics;

    double responseThreshold;
    double errorThreshold;
    double cpuThreshold;
    double memoryThreshold;

    static double average(const vector<double>& values) {

        if (values.empty()) {
            return 0;
        }

        double total = accumulate(
            values.begin(),
            values.end(),
            0.0
        );

        return total / values.size();
    }

    static string jsonEscape(const string& value) {

        string result;

        for (unsigned char ch : value) {

            switch (ch) {

                case '"':
                    result += "\\\"";
                    break;

                case '\\':
                    result += "\\\\";
                    break;

                case '\n':
                    result += "\\n";
                    break;

                case '\r':
                    result += "\\r";
                    break;

                case '\t':
                    result += "\\t";
                    break;

                default:
                    if (ch < 32) {
                        throw invalid_argument(
                            "Unsupported control character."
                        );
                    }

                    result += static_cast<char>(ch);
            }
        }

        return result;
    }

public:

    MonitoringSystem(
        double response = 500,
        double error = 5,
        double cpu = 80,
        double memory = 85
    ) :
        responseThreshold(response),
        errorThreshold(error),
        cpuThreshold(cpu),
        memoryThreshold(memory)
    {

        if (!isfinite(response) || response < 0 ||
            !isfinite(error) || error < 0 || error > 100 ||
            !isfinite(cpu) || cpu < 0 || cpu > 100 ||
            !isfinite(memory) || memory < 0 || memory > 100) {

            throw invalid_argument("Invalid monitoring thresholds.");
        }
    }

    void recordMetric(const Metric& metric) {

        metric.validate();

        metrics.push_back(metric);
    }

    Dashboard calculateDashboard() const {

        Dashboard dashboard;

        dashboard.totalRequests = metrics.size();

        if (metrics.empty()) {
            return dashboard;
        }

        vector<double> responses;
        vector<double> cpus;
        vector<double> memories;

        size_t errors = 0;

        for (const auto& metric : metrics) {

            responses.push_back(metric.responseTime);
            cpus.push_back(metric.cpuUsage);
            memories.push_back(metric.memoryUsage);

            if (metric.statusCode >= 500) {
                ++errors;
            }
        }

        dashboard.averageResponseTime = average(responses);

        dashboard.errorRate =
            static_cast<double>(errors) /
            metrics.size() * 100.0;

        dashboard.averageCPU = average(cpus);

        dashboard.averageMemory = average(memories);

        return dashboard;
    }

    vector<Alert> evaluateAlerts() const {

        Dashboard dashboard = calculateDashboard();

        vector<Alert> alerts;

        auto check = [&](string name,
                         double value,
                         double threshold,
                         string severity) {

            if (value > threshold) {

                alerts.push_back({
                    name,
                    value,
                    threshold,
                    severity,
                    name + " exceeded threshold"
                });
            }
        };

        check(
            "response_time",
            dashboard.averageResponseTime,
            responseThreshold,
            "WARNING"
        );

        check(
            "error_rate",
            dashboard.errorRate,
            errorThreshold,
            "CRITICAL"
        );

        check(
            "cpu_usage",
            dashboard.averageCPU,
            cpuThreshold,
            "WARNING"
        );

        check(
            "memory_usage",
            dashboard.averageMemory,
            memoryThreshold,
            "WARNING"
        );

        return alerts;
    }

    void displayDashboard() const {

        Dashboard dashboard = calculateDashboard();

        cout << fixed << setprecision(2);

        cout << "\n========== MONITORING DASHBOARD ==========\n";

        cout << "Total Requests: "
             << dashboard.totalRequests << '\n';

        cout << "Average Response Time: "
             << dashboard.averageResponseTime << " ms\n";

        cout << "Error Rate: "
             << dashboard.errorRate << "%\n";

        cout << "Average CPU: "
             << dashboard.averageCPU << "%\n";

        cout << "Average Memory: "
             << dashboard.averageMemory << "%\n";

        cout << "\n========== ACTIVE ALERTS ==========\n";

        vector<Alert> alerts = evaluateAlerts();

        if (alerts.empty()) {
            cout << "No active alerts.\n";
        }

        for (const auto& alert : alerts) {

            cout << "[" << alert.severity << "] "
                 << alert.message
                 << ": " << alert.value
                 << " > " << alert.threshold
                 << '\n';
        }
    }

    void exportDashboard(const string& filename) const {

        if (filename.empty()) {
            throw invalid_argument("Filename cannot be empty.");
        }

        Dashboard dashboard = calculateDashboard();
        vector<Alert> alerts = evaluateAlerts();

        ofstream file(filename);

        if (!file.is_open()) {
            throw runtime_error("Unable to open export file.");
        }

        file << fixed << setprecision(2);

        file << "{\n";
        file << "  \"dashboard\": {\n";

        file << "    \"total_requests\": "
             << dashboard.totalRequests << ",\n";

        file << "    \"average_response_time_ms\": "
             << dashboard.averageResponseTime << ",\n";

        file << "    \"error_rate_percent\": "
             << dashboard.errorRate << ",\n";

        file << "    \"average_cpu_usage\": "
             << dashboard.averageCPU << ",\n";

        file << "    \"average_memory_usage\": "
             << dashboard.averageMemory << "\n";

        file << "  },\n";
        file << "  \"alerts\": [\n";

        for (size_t i = 0; i < alerts.size(); ++i) {

            const auto& alert = alerts[i];

            file << "    {\n";

            file << "      \"metric\": \""
                 << jsonEscape(alert.metric) << "\",\n";

            file << "      \"value\": "
                 << alert.value << ",\n";

            file << "      \"threshold\": "
                 << alert.threshold << ",\n";

            file << "      \"severity\": \""
                 << jsonEscape(alert.severity) << "\"\n";

            file << "    }";

            if (i + 1 < alerts.size()) {
                file << ",";
            }

            file << "\n";
        }

        file << "  ]\n";
        file << "}\n";

        if (!file.good()) {
            throw runtime_error("Failed to write dashboard.");
        }

        cout << "\nDashboard exported successfully.\n";
    }
};

int main() {

    try {

        MonitoringSystem monitoring(
            500,
            5,
            80,
            85
        );

        vector<Metric> samples = {

            {"2026-12-16T10:00:00Z",
             "api-service", 120, 200, 45, 60},

            {"2026-12-16T10:01:00Z",
             "api-service", 650, 500, 85, 75},

            {"2026-12-16T10:02:00Z",
             "database", 300, 200, 70, 90},

            {"2026-12-16T10:03:00Z",
             "database", 700, 503, 90, 95},

            {"2026-12-16T10:04:00Z",
             "api-service", 250, 200, 55, 65}
        };

        for (const auto& metric : samples) {
            monitoring.recordMetric(metric);
        }

        monitoring.displayDashboard();

        monitoring.exportDashboard(
            "grafana_dashboard.json"
        );

    }
    catch (const exception& error) {

        cerr << "Monitoring error: "
             << error.what() << '\n';

        return 1;
    }

    return 0;
}
