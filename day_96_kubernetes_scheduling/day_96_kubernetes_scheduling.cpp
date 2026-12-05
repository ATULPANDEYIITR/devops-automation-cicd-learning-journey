#include <algorithm>
#include <cassert>
#include <cmath>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <tuple>
#include <vector>

using namespace std;

/*
 * Kubernetes Scheduling and Resource Governance Engine
 *
 * C++17 implementation of:
 * - Resource requests and limits
 * - Node allocatable capacity
 * - Required and preferred node affinity
 * - Node selectors
 * - Taints and tolerations
 * - Scheduling filters and scoring
 * - Priority-based scheduling
 * - Resource reservation and release
 *
 * Compile:
 * g++ -std=c++17 -O2 -Wall -Wextra -pedantic scheduler.cpp -o scheduler
 */

class SchedulingException : public runtime_error {
public:
    explicit SchedulingException(const string& message)
        : runtime_error(message) {}
};

struct Resources {
    long long cpuMillicores = 0;
    long long memoryMiB = 0;

    Resources(long long cpu = 0, long long memory = 0)
        : cpuMillicores(cpu), memoryMiB(memory) {
        if (cpu < 0 || memory < 0) {
            throw SchedulingException("Negative resource quantity.");
        }
    }

    bool fits(const Resources& requested) const {
        return cpuMillicores >= requested.cpuMillicores &&
               memoryMiB >= requested.memoryMiB;
    }

    Resources operator+(const Resources& other) const {
        if (
            cpuMillicores > LLONG_MAX - other.cpuMillicores ||
            memoryMiB > LLONG_MAX - other.memoryMiB
        ) {
            throw SchedulingException("Resource arithmetic overflow.");
        }

        return Resources(
            cpuMillicores + other.cpuMillicores,
            memoryMiB + other.memoryMiB
        );
    }

    Resources operator-(const Resources& other) const {
        if (!fits(other)) {
            throw SchedulingException("Resource underflow.");
        }

        return Resources(
            cpuMillicores - other.cpuMillicores,
            memoryMiB - other.memoryMiB
        );
    }
};

enum class Operator {
    In,
    NotIn,
    Exists,
    DoesNotExist
};

enum class TaintEffect {
    NoSchedule,
    PreferNoSchedule,
    NoExecute
};

string toString(TaintEffect effect) {
    switch (effect) {
        case TaintEffect::NoSchedule:
            return "NoSchedule";
        case TaintEffect::PreferNoSchedule:
            return "PreferNoSchedule";
        case TaintEffect::NoExecute:
            return "NoExecute";
    }

    return "Unknown";
}

struct MatchExpression {
    string key;
    Operator operation;
    vector<string> values;

    bool matches(const map<string, string>& labels) const {
        auto it = labels.find(key);
        bool exists = it != labels.end();

        switch (operation) {
            case Operator::In:
                return exists &&
                    find(values.begin(), values.end(), it->second)
                    != values.end();

            case Operator::NotIn:
                return !exists ||
                    find(values.begin(), values.end(), it->second)
                    == values.end();

            case Operator::Exists:
                return exists;

            case Operator::DoesNotExist:
                return !exists;
        }

        return false;
    }
};

struct AffinityTerm {
    vector<MatchExpression> expressions;

    bool matches(const map<string, string>& labels) const {
        return !expressions.empty() &&
            all_of(
                expressions.begin(),
                expressions.end(),
                [&](const MatchExpression& expression) {
                    return expression.matches(labels);
                }
            );
    }
};

struct Taint {
    string key;
    string value;
    TaintEffect effect;
};

struct Toleration {
    string key;
    string value;
    bool existsOperator = false;
    optional<TaintEffect> effect;

    bool tolerates(const Taint& taint) const {
        if (effect && *effect != taint.effect) {
            return false;
        }

        if (key.empty()) {
            if (!existsOperator) {
                return false;
            }
        } else if (key != taint.key) {
            return false;
        }

        if (existsOperator) {
            return true;
        }

        return value == taint.value;
    }
};

struct Pod {
    string name;
    Resources requests;
    Resources limits;

    map<string, string> selector;
    vector<AffinityTerm> requiredAffinity;
    vector<AffinityTerm> preferredAffinity;
    vector<Toleration> tolerations;

    int priority = 0;
    bool running = false;
    optional<string> assignedNode;

    Pod(
        string podName,
        Resources requested,
        Resources limited,
        int podPriority = 0
    )
        : name(move(podName)),
          requests(requested),
          limits(limited),
          priority(podPriority) {

        if (name.empty()) {
            throw SchedulingException("Pod name is required.");
        }

        if (!limits.fits(requests)) {
            throw SchedulingException(
                "Pod limits must be at least its requests."
            );
        }

        if (priority < 0) {
            throw SchedulingException("Priority cannot be negative.");
        }
    }
};

class Node {
private:
    Resources capacity;
    Resources allocated;

public:
    string name;
    map<string, string> labels;
    vector<Taint> taints;
    set<string> assignedPods;
    bool unschedulable = false;

    Node(
        string nodeName,
        Resources nodeCapacity,
        map<string, string> nodeLabels
    )
        : capacity(nodeCapacity),
          allocated(0, 0),
          name(move(nodeName)),
          labels(move(nodeLabels)) {

        if (name.empty()) {
            throw SchedulingException("Node name is required.");
        }
    }

    Resources remaining() const {
        return capacity - allocated;
    }

    Resources getCapacity() const {
        return capacity;
    }

    Resources getAllocated() const {
        return allocated;
    }

    void reserve(const Pod& pod) {
        if (!remaining().fits(pod.requests)) {
            throw SchedulingException("Insufficient node capacity.");
        }

        if (assignedPods.count(pod.name)) {
            throw SchedulingException("Pod already assigned.");
        }

        allocated = allocated + pod.requests;
        assignedPods.insert(pod.name);
    }

    void release(const Pod& pod) {
        if (!assignedPods.count(pod.name)) {
            throw SchedulingException("Pod is not assigned to this node.");
        }

        allocated = allocated - pod.requests;
        assignedPods.erase(pod.name);
    }
};

struct Evaluation {
    bool eligible = false;
    vector<string> failures;
};

struct Candidate {
    Node* node;
    int score;
};

struct SchedulingResult {
    string pod;
    optional<string> selectedNode;
    vector<string> failures;
    map<string, int> scores;
};

class Scheduler {
private:
    vector<Node> nodes;

    static bool matchesAffinity(
        const vector<AffinityTerm>& terms,
        const map<string, string>& labels
    ) {
        if (terms.empty()) {
            return true;
        }

        return any_of(
            terms.begin(),
            terms.end(),
            [&](const AffinityTerm& term) {
                return term.matches(labels);
            }
        );
    }

    static bool tolerates(
        const Pod& pod,
        const Taint& taint
    ) {
        return any_of(
            pod.tolerations.begin(),
            pod.tolerations.end(),
            [&](const Toleration& toleration) {
                return toleration.tolerates(taint);
            }
        );
    }

    static int score(const Pod& pod, const Node& node) {
        int result = 0;

        for (const auto& term : pod.preferredAffinity) {
            if (term.matches(node.labels)) {
                result += 10;
            }
        }

        Resources remaining = node.remaining();
        Resources capacity = node.getCapacity();

        double cpuRatio = capacity.cpuMillicores
            ? static_cast<double>(remaining.cpuMillicores) /
              capacity.cpuMillicores
            : 0.0;

        double memoryRatio = capacity.memoryMiB
            ? static_cast<double>(remaining.memoryMiB) /
              capacity.memoryMiB
            : 0.0;

        result += static_cast<int>(
            min(cpuRatio, memoryRatio) * 100.0
        );

        for (const auto& taint : node.taints) {
            if (
                taint.effect == TaintEffect::PreferNoSchedule &&
                !tolerates(pod, taint)
            ) {
                result -= 20;
            }
        }

        return result;
    }

public:
    explicit Scheduler(vector<Node> clusterNodes)
        : nodes(move(clusterNodes)) {

        if (nodes.empty()) {
            throw SchedulingException("Cluster has no nodes.");
        }

        set<string> names;

        for (const auto& node : nodes) {
            if (!names.insert(node.name).second) {
                throw SchedulingException("Duplicate node name.");
            }
        }
    }

    Evaluation evaluate(const Pod& pod, const Node& node) const {
        Evaluation evaluation;

        if (node.unschedulable) {
            evaluation.failures.push_back("Node is unschedulable.");
        }

        if (!node.remaining().fits(pod.requests)) {
            evaluation.failures.push_back("Insufficient resources.");
        }

        for (const auto& [key, value] : pod.selector) {
            auto it = node.labels.find(key);

            if (it == node.labels.end() || it->second != value) {
                evaluation.failures.push_back(
                    "Node selector mismatch: " + key
                );
            }
        }

        if (!matchesAffinity(pod.requiredAffinity, node.labels)) {
            evaluation.failures.push_back(
                "Required affinity mismatch."
            );
        }

        for (const auto& taint : node.taints) {
            if (
                (
                    taint.effect == TaintEffect::NoSchedule ||
                    taint.effect == TaintEffect::NoExecute
                ) &&
                !tolerates(pod, taint)
            ) {
                evaluation.failures.push_back(
                    "Untolerated taint: " +
                    taint.key + ":" + toString(taint.effect)
                );
            }
        }

        evaluation.eligible = evaluation.failures.empty();

        return evaluation;
    }

    SchedulingResult schedule(Pod& pod) {
        if (pod.running || pod.assignedNode.has_value()) {
            throw SchedulingException("Pod is already scheduled.");
        }

        vector<Candidate> candidates;
        SchedulingResult result;
        result.pod = pod.name;

        for (auto& node : nodes) {
            Evaluation evaluation = evaluate(pod, node);

            if (!evaluation.eligible) {
                result.failures.insert(
                    result.failures.end(),
                    evaluation.failures.begin(),
                    evaluation.failures.end()
                );

                continue;
            }

            int nodeScore = score(pod, node);
            result.scores[node.name] = nodeScore;

            candidates.push_back({&node, nodeScore});
        }

        if (candidates.empty()) {
            return result;
        }

        sort(
            candidates.begin(),
            candidates.end(),
            [](const Candidate& a, const Candidate& b) {
                if (a.score != b.score) {
                    return a.score > b.score;
                }

                return a.node->name < b.node->name;
            }
        );

        Node* selected = candidates.front().node;

        // Reservation and pod state update occur together.
        selected->reserve(pod);
        pod.assignedNode = selected->name;
        pod.running = true;

        result.selectedNode = selected->name;

        return result;
    }

    void evict(Pod& pod) {
        if (!pod.running || !pod.assignedNode) {
            throw SchedulingException("Pod is not running.");
        }

        auto it = find_if(
            nodes.begin(),
            nodes.end(),
            [&](const Node& node) {
                return node.name == *pod.assignedNode;
            }
        );

        if (it == nodes.end()) {
            throw SchedulingException("Assigned node no longer exists.");
        }

        it->release(pod);

        pod.running = false;
        pod.assignedNode.reset();
    }

    void report() const {
        cout << "\nCLUSTER RESOURCE REPORT\n";

        for (const auto& node : nodes) {
            Resources capacity = node.getCapacity();
            Resources allocated = node.getAllocated();
            Resources remaining = node.remaining();

            cout << "\nNode: " << node.name << '\n';
            cout << "CPU capacity: "
                 << capacity.cpuMillicores << "m\n";
            cout << "Memory capacity: "
                 << capacity.memoryMiB << " MiB\n";
            cout << "CPU allocated: "
                 << allocated.cpuMillicores << "m\n";
            cout << "Memory allocated: "
                 << allocated.memoryMiB << " MiB\n";
            cout << "CPU remaining: "
                 << remaining.cpuMillicores << "m\n";
            cout << "Memory remaining: "
                 << remaining.memoryMiB << " MiB\n";

            cout << "Pods: ";

            for (const auto& pod : node.assignedPods) {
                cout << pod << ' ';
            }

            cout << '\n';
        }
    }

    const vector<Node>& getNodes() const {
        return nodes;
    }
};

int main() {
    try {
        vector<Node> cluster;

        cluster.emplace_back(
            "general-01",
            Resources(8000, 16384),
            map<string, string>{
                {"zone", "north"},
                {"workload", "general"},
                {"disk", "ssd"}
            }
        );

        cluster.emplace_back(
            "general-02",
            Resources(4000, 8192),
            map<string, string>{
                {"zone", "south"},
                {"workload", "general"},
                {"disk", "ssd"}
            }
        );

        cluster.emplace_back(
            "gpu-01",
            Resources(16000, 32768),
            map<string, string>{
                {"zone", "north"},
                {"workload", "gpu"},
                {"disk", "nvme"}
            }
        );

        cluster[2].taints.push_back({
            "dedicated",
            "gpu",
            TaintEffect::NoSchedule
        });

        cluster.emplace_back(
            "maintenance-01",
            Resources(4000, 8192),
            map<string, string>{
                {"workload", "general"}
            }
        );

        cluster[3].unschedulable = true;

        Scheduler scheduler(move(cluster));

        Pod web(
            "web-api",
            Resources(1000, 1024),
            Resources(2000, 2048),
            10
        );

        web.selector["workload"] = "general";

        Pod analytics(
            "analytics",
            Resources(2000, 4096),
            Resources(4000, 8192),
            20
        );

        analytics.requiredAffinity.push_back({
            {
                "zone",
                Operator::In,
                {"north"}
            }
        });

        Pod gpu(
            "gpu-training",
            Resources(6000, 12288),
            Resources(8000, 16384),
            50
        );

        gpu.selector["workload"] = "gpu";

        gpu.tolerations.push_back({
            "dedicated",
            "gpu",
            false,
            TaintEffect::NoSchedule
        });

        Pod unauthorized(
            "unauthorized-gpu",
            Resources(1000, 1024),
            Resources(2000, 2048)
        );

        unauthorized.selector["workload"] = "gpu";

        Pod oversized(
            "oversized",
            Resources(32000, 64000),
            Resources(32000, 64000)
        );

        vector<Pod*> workloads = {
            &web,
            &analytics,
            &gpu,
            &unauthorized,
            &oversized
        };

        sort(
            workloads.begin(),
            workloads.end(),
            [](const Pod* a, const Pod* b) {
                if (a->priority != b->priority) {
                    return a->priority > b->priority;
                }

                return a->name < b->name;
            }
        );

        cout << "KUBERNETES SCHEDULING ENGINE\n";
        cout << "============================\n";

        for (Pod* pod : workloads) {
            SchedulingResult result = scheduler.schedule(*pod);

            cout << "\nPod: " << result.pod << '\n';

            if (result.selectedNode) {
                cout << "Scheduled on: "
                     << *result.selectedNode << '\n';
            } else {
                cout << "Status: Pending\n";

                for (const auto& failure : result.failures) {
                    cout << "  Rejection: " << failure << '\n';
                }
            }
        }

        assert(web.running);
        assert(analytics.running);
        assert(gpu.running);
        assert(!unauthorized.running);
        assert(!oversized.running);

        scheduler.report();

        scheduler.evict(gpu);

        assert(!gpu.running);
        assert(!gpu.assignedNode.has_value());

        cout << "\nAll scheduling and resource assertions passed.\n";

    } catch (const exception& error) {
        cerr << "Scheduling engine error: "
             << error.what() << '\n';

        return 1;
    }

    return 0;
}
