// qrl-deposit-send — build, sign, and submit an ML-DSA-87-signed
// tx against the QRL 2.0 deposit contract.
//
// Closes the gap between the dashboard's non-custodial submit proxy
// (which only forwards an operator-signed rawTx) and an actually
// accepted deposit on-chain: this tool signs the tx with ML-DSA-87
// from a raw seed (DEV/TEST) or a file-loaded extended seed.
//
// Usage:
//
//	qrl-deposit-send \
//	    --seed          <48-byte hex, DEV/TEST only>  (or --seed-file)
//	    --chain-id      32333                          (QRL 2.0 localnet standard)
//	    --to            Q4242424242...4242             (deposit contract)
//	    --value-qrl     2000                           (minimum stake)
//	    --data          <calldata hex from /api/staking/build-deposit-call>
//	    --gas-limit     1000000
//	    --gas-fee-cap   2000000000                     (wei)
//	    --gas-tip-cap   1000000000                     (wei)
//	    --nonce         0                              (or --auto-nonce)
//	    --rpc           http://127.0.0.1:9545          (execution RPC)
//	    --submit                                       (actually send it)
//
// Without --submit the tool prints the signed rawTx hex and exits.
// With --submit it POSTs qrl_sendRawTransaction and prints the
// returned tx hash (or the RPC error verbatim).
//
// Build:
//
//	cd qrl-2.0/tools/qrl-deposit-send
//	go build -buildvcs=false -o qrl-deposit-send .
//
// End-to-end proof recipe (requires a funded account for the seed —
// add it to the genesis alloc + reset the chain first):
//
//	1. Derive the address for your dev seed:
//	       qrl-2.0/tools/mldsa87keygen/mldsa87keygen -seed <48-byte hex>
//	   (outputs {"address": "Q..."})
//
//	2. Add that address to docker/data/config/genesis-template.json
//	   with a non-zero balance:
//	       "Q<your-address>": { "balance": "0xde0b6b3a7640000" }  // 1 QRL
//
//	3. Reset the chain (qrl-chain-reset skill) so the new genesis is
//	   the canonical one.
//
//	4. Build the deposit calldata via /api/staking/build-deposit-call
//	   (copy the returned calldata + to + value).
//
//	5. Run qrl-deposit-send with the calldata + --submit.
//
//	6. Watch /api/validator/list for the new validator after the next
//	   epoch boundary (SLOTS_PER_EPOCH * SECONDS_PER_SLOT seconds
//	   after the deposit is included).

package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"math/big"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/theQRL/go-qrl/common"
	"github.com/theQRL/go-qrl/core/types"
	"github.com/theQRL/go-qrl/crypto/pqcrypto/wallet"
)

func main() {
	var (
		seedHex     = flag.String("seed", "", "48-byte hex seed (DEV/TEST)")
		seedFile    = flag.String("seed-file", "", "path to a file containing the hex seed (preferred)")
		chainID     = flag.Int64("chain-id", 32333, "chainId (32333 standard, 32334 rescue, 32335 moscow)")
		toAddr      = flag.String("to", "", "deposit contract Q-address (0x-less hex)")
		valueQRL    = flag.Float64("value-qrl", 2000.0, "value to send, in QRL")
		dataHex     = flag.String("data", "", "calldata hex (0x-prefixed, from /api/staking/build-deposit-call)")
		gasLimit    = flag.Uint64("gas-limit", 1_000_000, "gas limit")
		gasFeeCap   = flag.Uint64("gas-fee-cap", 2_000_000_000, "max fee per gas, wei")
		gasTipCap   = flag.Uint64("gas-tip-cap", 1_000_000_000, "max priority fee per gas, wei")
		nonce       = flag.Uint64("nonce", 0, "sender nonce (use --auto-nonce to query the RPC)")
		autoNonce   = flag.Bool("auto-nonce", false, "query the RPC for the sender's current nonce")
		rpcURL      = flag.String("rpc", "http://127.0.0.1:9545", "execution RPC endpoint")
		doSubmit    = flag.Bool("submit", false, "submit the signed tx via qrl_sendRawTransaction")
		verbose     = flag.Bool("verbose", false, "print intermediate encoded tx for debugging")
	)
	flag.Parse()

	seed, err := loadSeed(*seedHex, *seedFile)
	if err != nil {
		die("seed: %v", err)
	}

	w, err := wallet.RestoreFromSeedHex(seed)
	if err != nil {
		die("wallet restore: %v", err)
	}
	addr := w.GetAddress()
	fmt.Fprintf(os.Stderr, "from address: Q%x\n", addr[:])

	if *autoNonce {
		n, err := queryNonce(*rpcURL, fmt.Sprintf("Q%x", addr[:]))
		if err != nil {
			die("auto-nonce: %v", err)
		}
		*nonce = n
		fmt.Fprintf(os.Stderr, "auto-nonce:   %d\n", n)
	}

	toBytes, err := decodeAddressHex(*toAddr)
	if err != nil {
		die("to: %v", err)
	}
	toAddress := common.Address(toBytes)

	data, err := decodeDataHex(*dataHex)
	if err != nil {
		die("data: %v", err)
	}

	// QRL value is denominated like ETH: 10^18 wei per QRL.
	valueWei := new(big.Int).Mul(
		new(big.Int).SetUint64(uint64(*valueQRL*1e9)),
		new(big.Int).SetUint64(1e9),
	)

	txdata := &types.DynamicFeeTx{
		ChainID:   big.NewInt(*chainID),
		Nonce:     *nonce,
		GasTipCap: new(big.Int).SetUint64(*gasTipCap),
		GasFeeCap: new(big.Int).SetUint64(*gasFeeCap),
		Gas:       *gasLimit,
		To:        &toAddress,
		Value:     valueWei,
		Data:      data,
	}
	signer := types.NewZondSigner(big.NewInt(*chainID))
	tx, err := types.SignNewTx(w, signer, txdata)
	if err != nil {
		die("sign: %v", err)
	}

	rawBin, err := tx.MarshalBinary()
	if err != nil {
		die("marshal: %v", err)
	}
	rawHex := "0x" + hex.EncodeToString(rawBin)

	if *verbose {
		fmt.Fprintf(os.Stderr, "--- signed tx (%d bytes) ---\n", len(rawBin))
		fmt.Fprintf(os.Stderr, "chainId:   %d\n", *chainID)
		fmt.Fprintf(os.Stderr, "nonce:     %d\n", *nonce)
		fmt.Fprintf(os.Stderr, "to:        %s\n", *toAddr)
		fmt.Fprintf(os.Stderr, "value:     %s wei (= %.2f QRL)\n", valueWei.String(), *valueQRL)
		fmt.Fprintf(os.Stderr, "data:      %d bytes\n", len(data))
	}

	if !*doSubmit {
		fmt.Println(rawHex)
		fmt.Fprintln(os.Stderr, "not submitting (pass --submit to send)")
		return
	}

	txHash, err := submit(*rpcURL, rawHex)
	if err != nil {
		die("submit: %v", err)
	}
	fmt.Println(txHash)
}

// loadSeed returns the EXTENDED seed hex that
// wallet.RestoreFromSeedHex expects (descriptor || seed).
//
// go-qrllib ExtendedSeed = 3-byte descriptor || 48-byte seed.
// The canonical ML-DSA-87 descriptor is 0x010000; mldsa87keygen
// emits the raw 48-byte seed + descriptor as separate JSON fields.
// This helper accepts either form:
//
//   * 48-byte / 96-hex raw seed → prepend 0x010000 and return
//   * 51-byte / 102-hex extended seed → return as-is
//
// No 0x prefix on output.
func loadSeed(literal, path string) (string, error) {
	var raw string
	if literal != "" {
		fmt.Fprintln(os.Stderr, "WARNING: --seed on CLI leaks to /proc/<pid>/cmdline; use --seed-file for anything beyond DEV/TEST.")
		raw = strings.TrimPrefix(strings.TrimSpace(literal), "0x")
	} else if path != "" {
		b, err := os.ReadFile(path)
		if err != nil {
			return "", err
		}
		raw = strings.TrimPrefix(strings.TrimSpace(string(b)), "0x")
	} else {
		return "", fmt.Errorf("one of --seed or --seed-file required")
	}
	switch len(raw) {
	case 96: // 48-byte raw seed — prepend canonical ML-DSA-87 descriptor
		return "010000" + raw, nil
	case 102: // 51-byte extended seed — accepted as-is
		return raw, nil
	default:
		return "", fmt.Errorf("seed must be 96 hex (48-byte raw) or 102 hex (51-byte extended); got %d", len(raw))
	}
}

func decodeAddressHex(s string) ([common.AddressLength]byte, error) {
	var out [common.AddressLength]byte
	s = strings.TrimPrefix(strings.TrimPrefix(s, "0x"), "Q")
	b, err := hex.DecodeString(s)
	if err != nil {
		return out, err
	}
	if len(b) != common.AddressLength {
		return out, fmt.Errorf("address wrong length: got %d bytes, want %d", len(b), common.AddressLength)
	}
	copy(out[:], b)
	return out, nil
}

func decodeDataHex(s string) ([]byte, error) {
	s = strings.TrimPrefix(s, "0x")
	if s == "" {
		return nil, nil
	}
	return hex.DecodeString(s)
}

// queryNonce calls qrl_getTransactionCount(address, "pending") and
// returns the next available nonce for that address.
func queryNonce(rpcURL, fromAddr string) (uint64, error) {
	body := map[string]interface{}{
		"jsonrpc": "2.0",
		"method":  "qrl_getTransactionCount",
		"params":  []interface{}{fromAddr, "pending"},
		"id":      1,
	}
	buf, _ := json.Marshal(body)
	cli := &http.Client{Timeout: 5 * time.Second}
	resp, err := cli.Post(rpcURL, "application/json", bytes.NewReader(buf))
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()
	var reply struct {
		Result string         `json:"result"`
		Error  map[string]any `json:"error"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&reply); err != nil {
		return 0, err
	}
	if reply.Error != nil {
		return 0, fmt.Errorf("rpc error: %v", reply.Error)
	}
	n := new(big.Int)
	n.SetString(strings.TrimPrefix(reply.Result, "0x"), 16)
	return n.Uint64(), nil
}

// submit posts the signed rawTx via qrl_sendRawTransaction and
// returns the resulting tx hash (or a formatted RPC error).
func submit(rpcURL, rawHex string) (string, error) {
	body := map[string]interface{}{
		"jsonrpc": "2.0",
		"method":  "qrl_sendRawTransaction",
		"params":  []interface{}{rawHex},
		"id":      1,
	}
	buf, _ := json.Marshal(body)
	cli := &http.Client{Timeout: 10 * time.Second}
	resp, err := cli.Post(rpcURL, "application/json", bytes.NewReader(buf))
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	var reply struct {
		Result string         `json:"result"`
		Error  map[string]any `json:"error"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&reply); err != nil {
		return "", err
	}
	if reply.Error != nil {
		return "", fmt.Errorf("rpc error: %v", reply.Error)
	}
	return reply.Result, nil
}

func die(f string, args ...any) {
	fmt.Fprintf(os.Stderr, "qrl-deposit-send: "+f+"\n", args...)
	os.Exit(2)
}
