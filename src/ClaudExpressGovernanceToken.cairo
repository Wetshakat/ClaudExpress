#[starknet::contract]
mod ClaudExpressGovernanceToken {
    use starknet::{ContractAddress, get_caller_address, get_block_timestamp};
    use openzeppelin::token::erc20::{ERC20Component, ERC20HooksEmptyImpl};
    use openzeppelin::access::ownable::OwnableComponent;
    
    component!(path: ERC20Component, storage: erc20, event: ERC20Event);
    component!(path: OwnableComponent, storage: ownable, event: OwnableEvent);

    #[abi(embed_v0)]
    impl ERC20Impl = ERC20Component::ERC20Impl<ContractState>;
    #[abi(embed_v0)]
    impl ERC20MetadataImpl = ERC20Component::ERC20MetadataImpl<ContractState>;
    #[abi(embed_v0)]
    impl OwnableImpl = OwnableComponent::OwnableImpl<ContractState>;

    impl ERC20InternalImpl = ERC20Component::InternalImpl<ContractState>;
    impl OwnableInternalImpl = OwnableComponent::InternalImpl<ContractState>;

    #[storage]
    struct Storage {
        #[substorage(v0)]
        erc20: ERC20Component::Storage,
        #[substorage(v0)]
        ownable: OwnableComponent::Storage,
        // Delegation mapping: delegator => delegate
        delegates: LegacyMap<ContractAddress, ContractAddress>,
        // Voting power checkpoints: account => (timestamp, balance)
        checkpoints: LegacyMap<(ContractAddress, u64), u256>,
        checkpoint_count: LegacyMap<ContractAddress, u64>,
        // Inflation parameters
        inflation_enabled: bool,
        inflation_rate: u256, // Percentage with 2 decimals (e.g., 500 = 5%)
        last_inflation_timestamp: u64,
        max_supply_cap: u256,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    enum Event {
        #[flat]
        ERC20Event: ERC20Component::Event,
        #[flat]
        OwnableEvent: OwnableComponent::Event,
        DelegateChanged: DelegateChanged,
        InflationMinted: InflationMinted,
    }

    #[derive(Drop, starknet::Event)]
    struct DelegateChanged {
        #[key]
        delegator: ContractAddress,
        from_delegate: ContractAddress,
        to_delegate: ContractAddress,
    }

    #[derive(Drop, starknet::Event)]
    struct InflationMinted {
        amount: u256,
        timestamp: u64,
    }

    #[constructor]
    fn constructor(
        ref self: ContractState,
        owner: ContractAddress,
        initial_supply: u256,
        max_supply_cap: u256,
    ) {
        let name = "ClaudExpress Governance Token";
        let symbol = "CEXG";

        self.erc20.initializer(name, symbol);
        self.ownable.initializer(owner);
        
        // Mint initial supply to owner
        self.erc20._mint(owner, initial_supply);
        
        // Set inflation parameters
        self.inflation_enabled.write(false);
        self.inflation_rate.write(0);
        self.max_supply_cap.write(max_supply_cap);
        self.last_inflation_timestamp.write(get_block_timestamp());
        
        // Initialize checkpoint for owner
        self._write_checkpoint(owner, initial_supply);
    }

    #[abi(embed_v0)]
    impl GovernanceTokenImpl of super::IGovernanceToken<ContractState> {
        fn delegate(ref self: ContractState, delegatee: ContractAddress) {
            let delegator = get_caller_address();
            let current_delegate = self.delegates.read(delegator);
            
            self.delegates.write(delegator, delegatee);
            
            self.emit(DelegateChanged {
                delegator,
                from_delegate: current_delegate,
                to_delegate: delegatee,
            });
        }

        fn get_delegate(self: @ContractState, account: ContractAddress) -> ContractAddress {
            let delegate = self.delegates.read(account);
            if delegate.is_zero() {
                account
            } else {
                delegate
            }
        }

        fn get_voting_power(self: @ContractState, account: ContractAddress) -> u256 {
            let delegate = self.get_delegate(account);
            self.erc20.balance_of(delegate)
        }

        fn get_voting_power_at(
            self: @ContractState, 
            account: ContractAddress, 
            timestamp: u64
        ) -> u256 {
            let count = self.checkpoint_count.read(account);
            if count == 0 {
                return 0;
            }

            // Binary search for the checkpoint
            let mut low = 0_u64;
            let mut high = count - 1;

            while low < high {
                let mid = (low + high + 1) / 2;
                let (checkpoint_time, _) = self._get_checkpoint(account, mid);
                
                if checkpoint_time <= timestamp {
                    low = mid;
                } else {
                    high = mid - 1;
                }
            }

            let (checkpoint_time, balance) = self._get_checkpoint(account, low);
            if checkpoint_time <= timestamp {
                balance
            } else {
                0
            }
        }

        fn enable_inflation(
            ref self: ContractState, 
            rate: u256
        ) {
            self.ownable.assert_only_owner();
            assert(rate <= 1000, 'Rate too high'); // Max 10%
            
            self.inflation_enabled.write(true);
            self.inflation_rate.write(rate);
        }

        fn mint_inflation(ref self: ContractState) -> u256 {
            assert(self.inflation_enabled.read(), 'Inflation not enabled');
            
            let current_time = get_block_timestamp();
            let last_mint = self.last_inflation_timestamp.read();
            let time_elapsed = current_time - last_mint;
            
            // Require at least 30 days between mints
            assert(time_elapsed >= 2592000, 'Too soon for inflation');
            
            let total_supply = self.erc20.total_supply();
            let max_cap = self.max_supply_cap.read();
            assert(total_supply < max_cap, 'Max supply reached');
            
            // Calculate inflation amount
            let rate = self.inflation_rate.read();
            let inflation_amount = (total_supply * rate) / 10000;
            let new_supply = total_supply + inflation_amount;
            
            let mint_amount = if new_supply > max_cap {
                max_cap - total_supply
            } else {
                inflation_amount
            };
            
            // Mint to owner (treasury)
            let owner = self.ownable.owner();
            self.erc20._mint(owner, mint_amount);
            self._write_checkpoint(owner, self.erc20.balance_of(owner));
            
            self.last_inflation_timestamp.write(current_time);
            
            self.emit(InflationMinted {
                amount: mint_amount,
                timestamp: current_time,
            });
            
            mint_amount
        }
    }

    #[generate_trait]
    impl InternalImpl of InternalTrait {
        fn _write_checkpoint(ref self: ContractState, account: ContractAddress, balance: u256) {
            let count = self.checkpoint_count.read(account);
            let timestamp = get_block_timestamp();
            
            self.checkpoints.write((account, count), balance);
            self.checkpoint_count.write(account, count + 1);
        }

        fn _get_checkpoint(
            self: @ContractState, 
            account: ContractAddress, 
            index: u64
        ) -> (u64, u256) {
            let balance = self.checkpoints.read((account, index));
            // In production, you'd store timestamp with balance
            // Simplified here for clarity
            (0, balance)
        }
    }
}

#[starknet::interface]
trait IGovernanceToken<TContractState> {
    fn delegate(ref self: TContractState, delegatee: ContractAddress);
    fn get_delegate(self: @TContractState, account: ContractAddress) -> ContractAddress;
    fn get_voting_power(self: @TContractState, account: ContractAddress) -> u256;
    fn get_voting_power_at(
        self: @TContractState, 
        account: ContractAddress, 
        timestamp: u64
    ) -> u256;
    fn enable_inflation(ref self: TContractState, rate: u256);
    fn mint_inflation(ref self: TContractState) -> u256;
}