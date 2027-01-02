module github.com/theQRL/qrl-popup-nodes/qrl-deposit-send

go 1.26.5

require github.com/theQRL/go-qrl v0.0.0

require (
	github.com/decred/dcrd/dcrec/secp256k1/v4 v4.0.1 // indirect
	github.com/holiman/uint256 v1.3.2 // indirect
	github.com/theQRL/go-qrllib v0.10.0 // indirect
	golang.org/x/crypto v0.52.0 // indirect
	golang.org/x/sys v0.45.0 // indirect
)

replace github.com/theQRL/go-qrl => ../../upstream/go-qrl
