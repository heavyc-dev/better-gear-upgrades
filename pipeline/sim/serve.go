// bguserve plays fights for pipeline/measure_worth.py, which writes this into the simulator as
// cmd/bguserve. Started once, it reads a request a line, {"id", "request": a RaidSimRequest}, plays as
// many at once as it has processors, each on one, and answers a line each as they finish: what the
// scripts read of a result, and nothing else. A program started for every request loads the whole
// database each time and writes out a report of 300 KB.
package main

import (
	"bufio"
	"encoding/json"
	"os"
	"runtime"
	"runtime/debug"
	"sync"

	"github.com/wowsims/forever/sim"
	"github.com/wowsims/forever/sim/core"
	"github.com/wowsims/forever/sim/core/proto"
	_ "github.com/wowsims/forever/sim/encounters"
	"google.golang.org/protobuf/encoding/protojson"
)

type asked struct {
	ID      int             `json:"id"`
	Request json.RawMessage `json:"request"`
}

type answer struct {
	ID     int     `json:"id"`
	Error  string  `json:"error,omitempty"`
	DPS    float64 `json:"dps"` // The raid's: the player and what they summon.
	HPS    float64 `json:"hps"`
	DTPS   float64 `json:"dtps"`
	Threat float64 `json:"threat"`
	Gained float64 `json:"gained"` // Mana, a fight.
	Spent  float64 `json:"spent"`
	Logs   string  `json:"logs,omitempty"`
}

func play(line asked) answer {
	out := answer{ID: line.ID}
	request := &proto.RaidSimRequest{}
	if err := (protojson.UnmarshalOptions{DiscardUnknown: true}).Unmarshal(line.Request, request); err != nil {
		out.Error = err.Error()
		return out
	}
	result := core.RunRaidSim(request)
	if result.Error != nil {
		out.Error = result.Error.Message
		if out.Error == "" {
			out.Error = "the simulator stopped"
		}
		return out
	}
	player := result.RaidMetrics.Parties[0].Players[0]
	out.DPS, out.HPS = result.RaidMetrics.Dps.GetAvg(), player.Hps.GetAvg()
	out.DTPS, out.Threat, out.Logs = player.Dtps.GetAvg(), player.Threat.GetAvg(), result.Logs
	for _, resource := range player.Resources {
		if resource.Type != proto.ResourceType_ResourceTypeMana {
			continue
		}
		if amount := resource.Gain / float64(request.SimOptions.Iterations); amount > 0 {
			out.Gained += amount
		} else {
			out.Spent -= amount
		}
	}
	return out
}

func main() {
	debug.SetGCPercent(400)
	sim.RegisterAll()
	lines, answers := make(chan asked), make(chan answer)
	var players sync.WaitGroup
	for range runtime.NumCPU() {
		players.Add(1)
		go func() {
			defer players.Done()
			for line := range lines {
				answers <- play(line)
			}
		}()
	}
	go func() {
		in := json.NewDecoder(bufio.NewReaderSize(os.Stdin, 1<<20))
		for {
			var line asked
			if in.Decode(&line) != nil {
				break
			}
			lines <- line
		}
		close(lines)
		players.Wait()
		close(answers)
	}()
	out := json.NewEncoder(os.Stdout)
	for one := range answers {
		if out.Encode(one) != nil {
			return
		}
	}
}
