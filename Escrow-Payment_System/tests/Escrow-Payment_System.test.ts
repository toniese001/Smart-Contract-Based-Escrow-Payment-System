import { describe, it, expect, beforeEach } from 'vitest';
import { Clarinet, Tx, Chain, Account, types } from '@hirosystems/clarinet-sdk';

describe('Prefect Platform Escrow Contract', () => {
  let chain;
  let accounts;
  let deployer, client, provider, arbitrator;

  beforeEach(() => {
    chain = new Chain();
    accounts = chain.accounts;
    deployer = accounts.get('deployer');
    client = accounts.get('wallet_1');
    provider = accounts.get('wallet_2');
    arbitrator = accounts.get('wallet_3');
  });

  describe('Escrow Creation', () => {
    it('should create a new escrow successfully', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'create-escrow',
          [
            types.principal(provider.address),
            types.uint(1000000), // 1 STX
            types.utf8('Web development project'),
            types.uint(100) // deadline
          ],
          client.address
        )
      ]);

      expect(block.receipts).toHaveLength(1);
      expect(block.receipts[0].result).toEqual(types.ok(types.uint(1)));
    });

    it('should fail to create escrow with invalid amount', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'create-escrow',
          [
            types.principal(provider.address),
            types.uint(0), // Invalid amount
            types.utf8('Web development project'),
            types.uint(100)
          ],
          client.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.err(types.uint(107)));
    });

    it('should fail when client and provider are the same', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'create-escrow',
          [
            types.principal(client.address), // Same as sender
            types.uint(1000000),
            types.utf8('Self-project'),
            types.uint(100)
          ],
          client.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.err(types.uint(105)));
    });
  });

  describe('Escrow Funding', () => {
    beforeEach(() => {
      // Create an escrow first
      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'create-escrow',
          [
            types.principal(provider.address),
            types.uint(1000000),
            types.utf8('Test project'),
            types.uint(100)
          ],
          client.address
        )
      ]);
    });

    it('should fund escrow successfully', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'fund-escrow',
          [types.uint(1)],
          client.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.bool(true)));
    });

    it('should fail when non-client tries to fund', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'fund-escrow',
          [types.uint(1)],
          provider.address // Wrong sender
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.err(types.uint(100)));
    });
  });

  describe('Work Completion and Fund Release', () => {
    beforeEach(() => {
      // Create and fund escrow
      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'create-escrow',
          [
            types.principal(provider.address),
            types.uint(1000000),
            types.utf8('Test project'),
            types.uint(100)
          ],
          client.address
        )
      ]);

      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'fund-escrow',
          [types.uint(1)],
          client.address
        )
      ]);
    });

    it('should mark work as completed by provider', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'mark-completed',
          [types.uint(1)],
          provider.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.bool(true)));
    });

    it('should release funds after work completion', () => {
      // Mark as completed first
      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'mark-completed',
          [types.uint(1)],
          provider.address
        )
      ]);

      // Then release funds
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'release-funds',
          [types.uint(1)],
          client.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.bool(true)));
    });

    it('should fail to release funds before completion', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'release-funds',
          [types.uint(1)],
          client.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.err(types.uint(103)));
    });
  });

  describe('Dispute Resolution', () => {
    beforeEach(() => {
      // Register arbitrator
      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'register-arbitrator',
          [types.principal(arbitrator.address)],
          deployer.address
        )
      ]);

      // Create and fund escrow
      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'create-escrow',
          [
            types.principal(provider.address),
            types.uint(1000000),
            types.utf8('Disputed project'),
            types.uint(100)
          ],
          client.address
        )
      ]);

      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'fund-escrow',
          [types.uint(1)],
          client.address
        )
      ]);
    });

    it('should raise dispute successfully', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'raise-dispute',
          [types.uint(1), types.principal(arbitrator.address)],
          client.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.bool(true)));
    });

    it('should resolve dispute in favor of provider', () => {
      // Raise dispute first
      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'raise-dispute',
          [types.uint(1), types.principal(arbitrator.address)],
          client.address
        )
      ]);

      // Resolve in favor of provider
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'resolve-dispute',
          [types.uint(1), types.bool(true)],
          arbitrator.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.bool(true)));
    });

    it('should resolve dispute in favor of client', () => {
      // Raise dispute first
      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'raise-dispute',
          [types.uint(1), types.principal(arbitrator.address)],
          client.address
        )
      ]);

      // Resolve in favor of client
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'resolve-dispute',
          [types.uint(1), types.bool(false)],
          arbitrator.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.bool(true)));
    });
  });

  describe('Read-only Functions', () => {
    it('should get contract stats', () => {
      const result = chain.callReadOnlyFn(
        'prefect-escrow',
        'get-contract-stats',
        [],
        deployer.address
      );

      expect(result.result).toBeTruthy();
    });

    it('should check arbitrator status', () => {
      // Register arbitrator first
      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'register-arbitrator',
          [types.principal(arbitrator.address)],
          deployer.address
        )
      ]);

      const result = chain.callReadOnlyFn(
        'prefect-escrow',
        'is-active-arbitrator',
        [types.principal(arbitrator.address)],
        deployer.address
      );

      expect(result.result).toEqual(types.bool(true));
    });

    it('should get user escrow count', () => {
      const result = chain.callReadOnlyFn(
        'prefect-escrow',
        'get-user-escrow-count',
        [types.principal(client.address)],
        deployer.address
      );

      expect(result.result).toEqual(types.uint(0));
    });
  });

  describe('Emergency Functions', () => {
    beforeEach(() => {
      // Create and fund escrow
      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'create-escrow',
          [
            types.principal(provider.address),
            types.uint(1000000),
            types.utf8('Emergency test'),
            types.uint(100)
          ],
          client.address
        )
      ]);

      chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'fund-escrow',
          [types.uint(1)],
          client.address
        )
      ]);
    });

    it('should allow emergency refund by contract owner', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'emergency-refund',
          [types.uint(1)],
          deployer.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.ok(types.bool(true)));
    });

    it('should fail emergency refund by non-owner', () => {
      const block = chain.mineBlock([
        Tx.contractCall(
          'prefect-escrow',
          'emergency-refund',
          [types.uint(1)],
          client.address
        )
      ]);

      expect(block.receipts[0].result).toEqual(types.err(types.uint(100)));
    });
  });
});