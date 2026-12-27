package parlia

import (
	"bytes"
	"math/big"
	"testing"

	"github.com/ethereum/go-ethereum/common"
	cmath "github.com/ethereum/go-ethereum/common/math"
	"github.com/ethereum/go-ethereum/consensus"
	"github.com/ethereum/go-ethereum/core/rawdb"
	"github.com/ethereum/go-ethereum/core/state"
	"github.com/ethereum/go-ethereum/core/systemcontracts"
	"github.com/ethereum/go-ethereum/core/tracing"
	"github.com/ethereum/go-ethereum/core/types"
	"github.com/ethereum/go-ethereum/crypto"
	"github.com/ethereum/go-ethereum/params"
	"github.com/ethereum/go-ethereum/triedb"
	"github.com/holiman/uint256"
)

func kronTestConfig(reward *big.Int, epoch uint64) *params.ChainConfig {
	zero := uint64(0)
	var br *cmath.HexOrDecimal256
	if reward != nil {
		v := cmath.HexOrDecimal256(*reward)
		br = &v
	}
	return &params.ChainConfig{
		ChainID:             big.NewInt(89601),
		HomesteadBlock:      big.NewInt(0),
		EIP150Block:         big.NewInt(0),
		EIP155Block:         big.NewInt(0),
		EIP158Block:         big.NewInt(0),
		ByzantiumBlock:      big.NewInt(0),
		ConstantinopleBlock: big.NewInt(0),
		PetersburgBlock:     big.NewInt(0),
		IstanbulBlock:       big.NewInt(0),
		MuirGlacierBlock:    big.NewInt(0),
		BerlinBlock:         big.NewInt(0),
		LondonBlock:         big.NewInt(0),
		RamanujanBlock:      big.NewInt(0),
		NielsBlock:          big.NewInt(0),
		MirrorSyncBlock:     big.NewInt(0),
		BrunoBlock:          big.NewInt(0),
		EulerBlock:          big.NewInt(0),
		NanoBlock:           big.NewInt(0),
		MoranBlock:          big.NewInt(0),
		GibbsBlock:          big.NewInt(0),
		PlanckBlock:         big.NewInt(0),
		LubanBlock:          big.NewInt(0),
		PlatoBlock:          big.NewInt(0),
		HertzBlock:          big.NewInt(0),
		HertzfixBlock:       big.NewInt(0),
		ShanghaiTime:        &zero,
		KeplerTime:          &zero,
		FeynmanTime:         &zero,
		FeynmanFixTime:      &zero,
		CancunTime:          &zero,
		BlobScheduleConfig:  &params.BlobScheduleConfig{Cancun: params.DefaultCancunBlobConfig},
		Parlia: &params.ParliaConfig{
			Period:      1,
			Epoch:       epoch,
			PurePoA:     true,
			BlockReward: br,
		},
	}
}

func makeKronGenesisExtra(vals []common.Address, blsKeys []types.BLSPublicKey) []byte {
	extra := make([]byte, extraVanity)
	extra = append(extra, byte(len(vals)))
	for i, v := range vals {
		extra = append(extra, v.Bytes()...)
		extra = append(extra, blsKeys[i].Bytes()...)
	}
	extra = append(extra, make([]byte, extraSeal)...)
	return extra
}

func newTestStateDB(t *testing.T) *state.StateDB {
	t.Helper()
	memdb := rawdb.NewMemoryDatabase()
	sdb, err := state.New(types.EmptyRootHash, state.NewDatabase(triedb.NewDatabase(memdb, nil), nil))
	if err != nil {
		t.Fatalf("failed to create state db: %v", err)
	}
	return sdb
}

func TestKronPurePoABlockRewardAndFees(t *testing.T) {
	cfg := kronTestConfig(big.NewInt(params.Ether), 30)

	vals := []common.Address{
		common.HexToAddress("0x0000000000000000000000000000000000000011"),
		common.HexToAddress("0x0000000000000000000000000000000000000022"),
		common.HexToAddress("0x0000000000000000000000000000000000000033"),
	}
	blsKeys := make([]types.BLSPublicKey, 3)
	for i := range blsKeys {
		blsKeys[i][0] = byte(i + 1)
	}

	genesis := &types.Header{
		Number:   big.NewInt(0),
		Time:     1700000000,
		GasLimit: 30_000_000,
		Extra:    makeKronGenesisExtra(vals, blsKeys),
	}
	chain := &finalizedHeaderChain{
		cfg:      cfg,
		current:  genesis,
		byHash:   map[common.Hash]*types.Header{genesis.Hash(): genesis},
		byNumber: map[uint64]*types.Header{0: genesis},
	}

	p := New(cfg, rawdb.NewMemoryDatabase(), nil, genesis.Hash())

	if iv, err := p.BlockInterval(chain, genesis); err != nil || iv != 1000 {
		t.Fatalf("expected 1000ms block interval, got %d (err=%v)", iv, err)
	}
	if ep, err := p.epochLength(chain, genesis, nil); err != nil || ep != 30 {
		t.Fatalf("expected epoch 30, got %d (err=%v)", ep, err)
	}

	// Empty block Finalize -> exact +1 KRON to coinbase, zero system txs.
	sdb := newTestStateDB(t)
	h1 := &types.Header{
		ParentHash: genesis.Hash(),
		Number:     big.NewInt(1),
		Time:       genesis.Time + 1,
		Coinbase:   vals[1],
		Difficulty: diffInTurn,
		GasLimit:   30_000_000,
	}
	var txs []*types.Transaction
	var receipts []*types.Receipt
	var sysTxs []*types.Transaction
	var usedGas uint64
	if err := p.Finalize(chain, h1, sdb, &txs, nil, nil, &receipts, &sysTxs, &usedGas, nil); err != nil {
		t.Fatalf("Finalize empty block failed: %v", err)
	}
	wantEmpty := uint256.NewInt(params.Ether)
	if got := sdb.GetBalance(vals[1]); got.Cmp(wantEmpty) != 0 {
		t.Fatalf("empty block coinbase balance = %s, want %s", got, wantEmpty)
	}
	if len(txs) != 0 || len(receipts) != 0 {
		t.Fatalf("expected zero synthetic system txs, got txs=%d receipts=%d", len(txs), len(receipts))
	}

	// Non-empty block FinalizeAndAssemble with SystemAddress priority fee.
	sdb2 := newTestStateDB(t)
	tip := uint256.NewInt(21_000_000_000_000)
	sdb2.AddBalance(consensus.SystemAddress, tip, tracing.BalanceIncreaseRewardTransactionFee)
	h1b := &types.Header{
		ParentHash: genesis.Hash(),
		Number:     big.NewInt(1),
		Time:       genesis.Time + 1,
		Coinbase:   vals[2],
		Difficulty: diffInTurn,
		GasLimit:   30_000_000,
	}
	blk, _, err := p.FinalizeAndAssemble(chain, h1b, sdb2, &types.Body{}, nil, nil)
	if err != nil {
		t.Fatalf("FinalizeAndAssemble failed: %v", err)
	}
	wantWithTip := new(uint256.Int).Add(wantEmpty, tip)
	if got := sdb2.GetBalance(vals[2]); got.Cmp(wantWithTip) != 0 {
		t.Fatalf("fee block coinbase balance = %s, want %s", got, wantWithTip)
	}
	if gotSys := sdb2.GetBalance(consensus.SystemAddress); gotSys.Sign() != 0 {
		t.Fatalf("expected SystemAddress cleared to 0, got %s", gotSys)
	}
	if len(blk.Transactions()) != 0 {
		t.Fatalf("expected zero synthetic system txs in assembled block, got %d", len(blk.Transactions()))
	}
}

func TestKronPurePoAEpochPreservesBLSKeys(t *testing.T) {
	cfg := kronTestConfig(big.NewInt(params.Ether), 30)
	vals := []common.Address{
		common.HexToAddress("0x0000000000000000000000000000000000000011"),
		common.HexToAddress("0x0000000000000000000000000000000000000022"),
		common.HexToAddress("0x0000000000000000000000000000000000000033"),
	}
	blsKeys := make([]types.BLSPublicKey, 3)
	for i := range blsKeys {
		blsKeys[i][0] = byte(0xA0 + i)
		blsKeys[i][47] = byte(0x50 + i)
	}

	genesis := &types.Header{
		Number:   big.NewInt(0),
		Time:     1700000000,
		GasLimit: 30_000_000,
		Extra:    makeKronGenesisExtra(vals, blsKeys),
	}
	parent29 := &types.Header{
		ParentHash: genesis.Hash(),
		Number:     big.NewInt(29),
		Time:       genesis.Time + 29,
		GasLimit:   30_000_000,
	}
	chain := &finalizedHeaderChain{
		cfg:     cfg,
		current: parent29,
		byHash: map[common.Hash]*types.Header{
			genesis.Hash():  genesis,
			parent29.Hash(): parent29,
		},
		byNumber: map[uint64]*types.Header{
			0:  genesis,
			29: parent29,
		},
	}

	p := New(cfg, rawdb.NewMemoryDatabase(), nil, genesis.Hash())
	snap29 := newSnapshot(cfg.Parlia, p.signatures, 29, parent29.Hash(), vals, blsKeys, nil)
	p.recentSnaps.Add(parent29.Hash(), snap29)

	epoch30 := &types.Header{
		ParentHash: parent29.Hash(),
		Number:     big.NewInt(30),
		Time:       parent29.Time + 1,
		GasLimit:   30_000_000,
	}
	if err := p.SetExtraData(chain, epoch30); err != nil {
		t.Fatalf("SetExtraData at epoch 30 failed: %v", err)
	}
	if err := p.verifyValidators(chain, epoch30); err != nil {
		t.Fatalf("verifyValidators at epoch 30 failed: %v", err)
	}
	parsedVals, parsedBLS, err := parseValidators(epoch30, cfg, 30)
	if err != nil {
		t.Fatalf("parseValidators at epoch 30 failed: %v", err)
	}
	if len(parsedVals) != 3 || len(parsedBLS) != 3 {
		t.Fatalf("expected 3 validators & BLS keys, got %d / %d", len(parsedVals), len(parsedBLS))
	}
	for i := range vals {
		if parsedVals[i] != vals[i] || !bytes.Equal(parsedBLS[i][:], blsKeys[i][:]) {
			t.Fatalf("validator[%d] mismatch after epoch", i)
		}
	}
}

func TestKronPurePoASystemTxDisabledAndCheckpointAlignment(t *testing.T) {
	cfg := kronTestConfig(big.NewInt(params.Ether), 30)
	p := New(cfg, rawdb.NewMemoryDatabase(), nil, common.Hash{})

	// PurePoA must never classify coinbase 0-gasPrice tx to BSC system addresses as a system tx.
	key, err := crypto.GenerateKey()
	if err != nil {
		t.Fatalf("generate key: %v", err)
	}
	coinbase := crypto.PubkeyToAddress(key.PublicKey)
	valContract := common.HexToAddress(systemcontracts.ValidatorContract)
	tx, err := types.SignTx(types.NewTransaction(0, valContract, big.NewInt(0), 21000, big.NewInt(0), nil), types.LatestSigner(cfg), key)
	if err != nil {
		t.Fatalf("sign tx: %v", err)
	}
	header := &types.Header{Number: big.NewInt(5), Coinbase: coinbase}
	if isSys, err := p.IsSystemTransaction(tx, header); err != nil || isSys {
		t.Fatalf("IsSystemTransaction = (%v, %v), want (false, nil)", isSys, err)
	}
	if p.IsSystemContract(&valContract) {
		t.Fatal("IsSystemContract returned true in PurePoA mode")
	}

	// Beyond FullImmutabilityThreshold (90k blocks), PurePoA aligns checkpoints to configured Epoch (30), not 1000+200.
	deep := int(params.FullImmutabilityThreshold) + 1
	if _, ok := p.snapshotCheckpointOffset(1200, deep); !ok {
		t.Fatal("expected block 1200 (multiple of 30) to be a valid checkpoint")
	}
	if off, ok := p.snapshotCheckpointOffset(1200, deep); !ok || off != 30 || (1200-off)%30 != 0 {
		t.Fatalf("unexpected checkpoint offset at 1200: off=%d ok=%v", off, ok)
	}
	if _, ok := p.snapshotCheckpointOffset(1210, deep); ok {
		t.Fatal("block 1210 (not multiple of 30) must not be treated as checkpoint")
	}
	if _, ok := p.snapshotCheckpointOffset(30, deep); ok {
		t.Fatal("block 30 must not trigger number > epochLen checkpoint")
	}
}
