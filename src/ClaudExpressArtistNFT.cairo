#[starknet::contract]
mod ClaudExpressArtistNFT {
    use starknet::{ContractAddress, get_caller_address};
    use openzeppelin::token::erc721::{ERC721Component, ERC721HooksEmptyImpl};
    use openzeppelin::introspection::src5::SRC5Component;
    use openzeppelin::access::ownable::OwnableComponent;
    
    component!(path: ERC721Component, storage: erc721, event: ERC721Event);
    component!(path: SRC5Component, storage: src5, event: SRC5Event);
    component!(path: OwnableComponent, storage: ownable, event: OwnableEvent);

    #[abi(embed_v0)]
    impl ERC721Impl = ERC721Component::ERC721Impl<ContractState>;
    #[abi(embed_v0)]
    impl ERC721MetadataImpl = ERC721Component::ERC721MetadataImpl<ContractState>;
    #[abi(embed_v0)]
    impl OwnableImpl = OwnableComponent::OwnableImpl<ContractState>;
    impl ERC721InternalImpl = ERC721Component::InternalImpl<ContractState>;
    impl OwnableInternalImpl = OwnableComponent::InternalImpl<ContractState>;

    #[storage]
    struct Storage {
        #[substorage(v0)]
        erc721: ERC721Component::Storage,
        #[substorage(v0)]
        src5: SRC5Component::Storage,
        #[substorage(v0)]
        ownable: OwnableComponent::Storage,
        // Token counter
        token_counter: u256,
        // Base URI for metadata
        base_uri: felt252,
        // Royalty information (EIP-2981)
        royalty_recipient: ContractAddress,
        royalty_percentage: u256, // Basis points (e.g., 1500 = 15%)
        // Whitelist mapping
        whitelist: LegacyMap<ContractAddress, bool>,
        whitelist_enabled: bool,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    enum Event {
        #[flat]
        ERC721Event: ERC721Component::Event,
        #[flat]
        SRC5Event: SRC5Component::Event,
        #[flat]
        OwnableEvent: OwnableComponent::Event,
        RoyaltyUpdated: RoyaltyUpdated,
        WhitelistUpdated: WhitelistUpdated,
        NFTMinted: NFTMinted,
    }

    #[derive(Drop, starknet::Event)]
    struct RoyaltyUpdated {
        recipient: ContractAddress,
        percentage: u256,
    }

    #[derive(Drop, starknet::Event)]
    struct WhitelistUpdated {
        #[key]
        account: ContractAddress,
        status: bool,
    }

    #[derive(Drop, starknet::Event)]
    struct NFTMinted {
        #[key]
        token_id: u256,
        #[key]
        minter: ContractAddress,
        recipient: ContractAddress,
    }

    #[constructor]
    fn constructor(
        ref self: ContractState,
        owner: ContractAddress,
        name: ByteArray,
        symbol: ByteArray,
        base_uri: felt252,
        royalty_recipient: ContractAddress,
        royalty_percentage: u256,
    ) {
        self.erc721.initializer(name, symbol, base_uri);
        self.ownable.initializer(owner);
        
        // Validate and set royalty (max 15%)
        assert(royalty_percentage <= 1500, 'Royalty too high');
        self.royalty_recipient.write(royalty_recipient);
        self.royalty_percentage.write(royalty_percentage);
        
        self.base_uri.write(base_uri);
        self.token_counter.write(1); // Start from token ID 1
        self.whitelist_enabled.write(false);
    }

    #[abi(embed_v0)]
    impl ArtistNFTImpl of super::IArtistNFT<ContractState> {
        fn mint(ref self: ContractState, recipient: ContractAddress) -> u256 {
            self.ownable.assert_only_owner();
            
            let token_id = self.token_counter.read();
            self.erc721._mint(recipient, token_id);
            
            self.token_counter.write(token_id + 1);
            
            self.emit(NFTMinted {
                token_id,
                minter: get_caller_address(),
                recipient,
            });
            
            token_id
        }

        fn mint_and_approve(
            ref self: ContractState,
            recipient: ContractAddress,
            marketplace: ContractAddress,
        ) -> u256 {
            self.ownable.assert_only_owner();
            
            let token_id = self.token_counter.read();
            self.erc721._mint(recipient, token_id);
            
            // Approve marketplace to transfer this token
            self.erc721._approve(marketplace, token_id);
            
            self.token_counter.write(token_id + 1);
            
            self.emit(NFTMinted {
                token_id,
                minter: get_caller_address(),
                recipient,
            });
            
            token_id
        }

        fn whitelist_mint(ref self: ContractState, recipient: ContractAddress) -> u256 {
            assert(self.whitelist_enabled.read(), 'Whitelist not enabled');
            
            let caller = get_caller_address();
            assert(self.whitelist.read(caller), 'Not whitelisted');
            
            let token_id = self.token_counter.read();
            self.erc721._mint(recipient, token_id);
            
            self.token_counter.write(token_id + 1);
            
            // Remove from whitelist after minting (one mint per whitelist spot)
            self.whitelist.write(caller, false);
            
            self.emit(NFTMinted {
                token_id,
                minter: caller,
                recipient,
            });
            
            token_id
        }

        fn set_base_uri(ref self: ContractState, new_base_uri: felt252) {
            self.ownable.assert_only_owner();
            self.base_uri.write(new_base_uri);
        }

        fn get_base_uri(self: @ContractState) -> felt252 {
            self.base_uri.read()
        }

        fn set_royalty_info(
            ref self: ContractState,
            recipient: ContractAddress,
            percentage: u256,
        ) {
            self.ownable.assert_only_owner();
            assert(percentage <= 1500, 'Royalty too high'); // Max 15%
            
            self.royalty_recipient.write(recipient);
            self.royalty_percentage.write(percentage);
            
            self.emit(RoyaltyUpdated {
                recipient,
                percentage,
            });
        }

        fn royalty_info(
            self: @ContractState,
            token_id: u256,
            sale_price: u256,
        ) -> (ContractAddress, u256) {
            // Verify token exists
            assert(self.erc721._exists(token_id), 'Token does not exist');
            
            let recipient = self.royalty_recipient.read();
            let percentage = self.royalty_percentage.read();
            
            // Calculate royalty amount (basis points)
            let royalty_amount = (sale_price * percentage) / 10000;
            
            (recipient, royalty_amount)
        }

        fn add_to_whitelist(ref self: ContractState, account: ContractAddress) {
            self.ownable.assert_only_owner();
            self.whitelist.write(account, true);
            
            self.emit(WhitelistUpdated {
                account,
                status: true,
            });
        }

        fn remove_from_whitelist(ref self: ContractState, account: ContractAddress) {
            self.ownable.assert_only_owner();
            self.whitelist.write(account, false);
            
            self.emit(WhitelistUpdated {
                account,
                status: false,
            });
        }

        fn is_whitelisted(self: @ContractState, account: ContractAddress) -> bool {
            self.whitelist.read(account)
        }

        fn enable_whitelist(ref self: ContractState, enabled: bool) {
            self.ownable.assert_only_owner();
            self.whitelist_enabled.write(enabled);
        }

        fn is_whitelist_enabled(self: @ContractState) -> bool {
            self.whitelist_enabled.read()
        }

        fn total_supply(self: @ContractState) -> u256 {
            self.token_counter.read() - 1 // Subtract 1 since we start from ID 1
        }
    }
}

#[starknet::interface]
trait IArtistNFT<TContractState> {
    fn mint(ref self: TContractState, recipient: ContractAddress) -> u256;
    fn whitelist_mint(ref self: TContractState, recipient: ContractAddress) -> u256;
    fn set_base_uri(ref self: TContractState, new_base_uri: felt252);
    fn get_base_uri(self: @TContractState) -> felt252;
    fn set_royalty_info(
        ref self: TContractState,
        recipient: ContractAddress,
        percentage: u256,
    );
    fn royalty_info(
        self: @TContractState,
        token_id: u256,
        sale_price: u256,
    ) -> (ContractAddress, u256);
    fn add_to_whitelist(ref self: TContractState, account: ContractAddress);
    fn remove_from_whitelist(ref self: TContractState, account: ContractAddress);
    fn is_whitelisted(self: @TContractState, account: ContractAddress) -> bool;
    fn enable_whitelist(ref self: TContractState, enabled: bool);
    fn is_whitelist_enabled(self: @TContractState) -> bool;
    fn total_supply(self: @TContractState) -> u256;
}