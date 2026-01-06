// ========================================
// GOVERNANCE TOKEN TESTS
// ========================================

#[cfg(test)]
mod governance_token_tests {
    use super::super::ClaudExpressGovernanceToken;
    use starknet::{ContractAddress, contract_address_const};
    use starknet::testing::{set_caller_address, set_contract_address, set_block_timestamp};

    fn OWNER() -> ContractAddress {
        contract_address_const::<'owner'>()
    }

    fn USER1() -> ContractAddress {
        contract_address_const::<'user1'>()
    }

    fn USER2() -> ContractAddress {
        contract_address_const::<'user2'>()
    }

    fn deploy_token() -> ContractAddress {
        let initial_supply: u256 = 100_000_000_000_000_000_000_000_000; // 100M tokens
        let max_supply: u256 = 500_000_000_000_000_000_000_000_000; // 500M tokens
        
        let mut constructor_args = array![
            OWNER().into(),
            initial_supply.low.into(),
            initial_supply.high.into(),
            max_supply.low.into(),
            max_supply.high.into(),
        ];
        
        starknet::deploy_syscall(
            ClaudExpressGovernanceToken::TEST_CLASS_HASH.try_into().unwrap(),
            0,
            constructor_args.span(),
            false
        ).unwrap()
    }

    #[test]
    fn test_initial_state() {
        let token_address = deploy_token();
        let token = IGovernanceTokenDispatcher { contract_address: token_address };
        let erc20 = IERC20Dispatcher { contract_address: token_address };
        
        // Check initial supply minted to owner
        let owner_balance = erc20.balance_of(OWNER());
        assert(owner_balance == 100_000_000_000_000_000_000_000_000, 'Wrong initial supply');
        
        // Check token metadata
        assert(erc20.name() == "ClaudExpress Governance Token", 'Wrong name');
        assert(erc20.symbol() == "CEXG", 'Wrong symbol');
        assert(erc20.decimals() == 18, 'Wrong decimals');
    }

    #[test]
    fn test_transfer() {
        let token_address = deploy_token();
        let erc20 = IERC20Dispatcher { contract_address: token_address };
        
        set_caller_address(OWNER());
        
        let transfer_amount: u256 = 1_000_000_000_000_000_000_000; // 1000 tokens
        erc20.transfer(USER1(), transfer_amount);
        
        assert(erc20.balance_of(USER1()) == transfer_amount, 'Transfer failed');
        assert(
            erc20.balance_of(OWNER()) == 99_999_000_000_000_000_000_000_000,
            'Owner balance wrong'
        );
    }

    #[test]
    fn test_delegation() {
        let token_address = deploy_token();
        let token = IGovernanceTokenDispatcher { contract_address: token_address };
        let erc20 = IERC20Dispatcher { contract_address: token_address };
        
        // Owner transfers tokens to USER1
        set_caller_address(OWNER());
        erc20.transfer(USER1(), 10_000_000_000_000_000_000_000); // 10k tokens
        
        // USER1 delegates to USER2
        set_caller_address(USER1());
        token.delegate(USER2());
        
        // Check delegation
        assert(token.get_delegate(USER1()) == USER2(), 'Delegation failed');
        
        // Check voting power
        let voting_power = token.get_voting_power(USER1());
        assert(voting_power == 10_000_000_000_000_000_000_000, 'Wrong voting power');
    }

    #[test]
    fn test_enable_inflation() {
        let token_address = deploy_token();
        let token = IGovernanceTokenDispatcher { contract_address: token_address };
        
        set_caller_address(OWNER());
        
        // Enable 5% inflation
        token.enable_inflation(500); // 500 basis points = 5%
    }

    #[test]
    #[should_panic(expected: ('Rate too high',))]
    fn test_inflation_rate_too_high() {
        let token_address = deploy_token();
        let token = IGovernanceTokenDispatcher { contract_address: token_address };
        
        set_caller_address(OWNER());
        
        // Try to enable 15% inflation (should fail, max is 10%)
        token.enable_inflation(1500);
    }

    #[test]
    fn test_mint_inflation() {
        let token_address = deploy_token();
        let token = IGovernanceTokenDispatcher { contract_address: token_address };
        let erc20 = IERC20Dispatcher { contract_address: token_address };
        
        set_caller_address(OWNER());
        
        // Enable inflation
        token.enable_inflation(500); // 5%
        
        // Set timestamp to 30 days later
        set_block_timestamp(2592000); // 30 days in seconds
        
        // Mint inflation
        let minted = token.mint_inflation();
        
        // Should mint 5% of 100M = 5M tokens
        let expected: u256 = 5_000_000_000_000_000_000_000_000;
        assert(minted == expected, 'Wrong inflation amount');
        
        // Check new total supply
        let new_supply = erc20.total_supply();
        assert(new_supply == 105_000_000_000_000_000_000_000_000, 'Wrong total supply');
    }

    #[test]
    #[should_panic(expected: ('Too soon for inflation',))]
    fn test_inflation_too_soon() {
        let token_address = deploy_token();
        let token = IGovernanceTokenDispatcher { contract_address: token_address };
        
        set_caller_address(OWNER());
        
        token.enable_inflation(500);
        
        // Try to mint immediately (should fail, need 30 days)
        token.mint_inflation();
    }
}

// ========================================
// ARTIST NFT TESTS
// ========================================

#[cfg(test)]
mod artist_nft_tests {
    use super::super::ClaudExpressArtistNFT;
    use starknet::{ContractAddress, contract_address_const};
    use starknet::testing::set_caller_address;

    fn ARTIST() -> ContractAddress {
        contract_address_const::<'artist'>()
    }

    fn COLLECTOR() -> ContractAddress {
        contract_address_const::<'collector'>()
    }

    fn MARKETPLACE() -> ContractAddress {
        contract_address_const::<'marketplace'>()
    }

    fn deploy_nft() -> ContractAddress {
        let name: ByteArray = "Test Art Collection";
        let symbol: ByteArray = "TART";
        let base_uri: felt252 = 'ipfs://QmTest';
        let royalty_percentage: u256 = 1000; // 10%
        
        let mut constructor_args = array![
            ARTIST().into(),
            // Simplified - actual deployment needs proper serialization
        ];
        
        starknet::deploy_syscall(
            ClaudExpressArtistNFT::TEST_CLASS_HASH.try_into().unwrap(),
            0,
            constructor_args.span(),
            false
        ).unwrap()
    }

    #[test]
    fn test_mint_nft() {
        let nft_address = deploy_nft();
        let nft = IArtistNFTDispatcher { contract_address: nft_address };
        let erc721 = IERC721Dispatcher { contract_address: nft_address };
        
        set_caller_address(ARTIST());
        
        // Mint NFT
        let token_id = nft.mint(COLLECTOR());
        
        assert(token_id == 1, 'Wrong token ID');
        assert(erc721.owner_of(1) == COLLECTOR(), 'Wrong owner');
        assert(nft.total_supply() == 1, 'Wrong supply');
    }

    #[test]
    fn test_mint_multiple() {
        let nft_address = deploy_nft();
        let nft = IArtistNFTDispatcher { contract_address: nft_address };
        
        set_caller_address(ARTIST());
        
        let token_id1 = nft.mint(COLLECTOR());
        let token_id2 = nft.mint(COLLECTOR());
        let token_id3 = nft.mint(COLLECTOR());
        
        assert(token_id1 == 1, 'Wrong ID 1');
        assert(token_id2 == 2, 'Wrong ID 2');
        assert(token_id3 == 3, 'Wrong ID 3');
        assert(nft.total_supply() == 3, 'Wrong supply');
    }

    #[test]
    #[should_panic(expected: ('Caller is not the owner',))]
    fn test_mint_unauthorized() {
        let nft_address = deploy_nft();
        let nft = IArtistNFTDispatcher { contract_address: nft_address };
        
        // Try to mint as non-owner
        set_caller_address(COLLECTOR());
        nft.mint(COLLECTOR());
    }

    #[test]
    fn test_mint_and_approve() {
        let nft_address = deploy_nft();
        let nft = IArtistNFTDispatcher { contract_address: nft_address };
        let erc721 = IERC721Dispatcher { contract_address: nft_address };
        
        set_caller_address(ARTIST());
        
        // Mint and approve marketplace
        let token_id = nft.mint_and_approve(ARTIST(), MARKETPLACE());
        
        assert(token_id == 1, 'Wrong token ID');
        assert(erc721.get_approved(1) == MARKETPLACE(), 'Not approved');
    }

    #[test]
    fn test_royalty_info() {
        let nft_address = deploy_nft();
        let nft = IArtistNFTDispatcher { contract_address: nft_address };
        
        set_caller_address(ARTIST());
        nft.mint(COLLECTOR());
        
        // Check royalty for 1 ETH sale
        let sale_price: u256 = 1_000_000_000_000_000_000; // 1 ETH
        let (recipient, amount) = nft.royalty_info(1, sale_price);
        
        assert(recipient == ARTIST(), 'Wrong royalty recipient');
        assert(amount == 100_000_000_000_000_000, 'Wrong royalty amount'); // 10% = 0.1 ETH
    }

    #[test]
    fn test_set_royalty_info() {
        let nft_address = deploy_nft();
        let nft = IArtistNFTDispatcher { contract_address: nft_address };
        
        set_caller_address(ARTIST());
        
        let new_recipient = COLLECTOR();
        nft.set_royalty_info(new_recipient, 1500); // 15%
        
        nft.mint(COLLECTOR());
        
        let (recipient, amount) = nft.royalty_info(1, 1_000_000_000_000_000_000);
        assert(recipient == new_recipient, 'Royalty not updated');
        assert(amount == 150_000_000_000_000_000, 'Wrong new royalty'); // 15%
    }

    #[test]
    #[should_panic(expected: ('Royalty too high',))]
    fn test_royalty_too_high() {
        let nft_address = deploy_nft();
        let nft = IArtistNFTDispatcher { contract_address: nft_address };
        
        set_caller_address(ARTIST());
        
        // Try to set 20% royalty (should fail, max is 15%)
        nft.set_royalty_info(ARTIST(), 2000);
    }

    #[test]
    fn test_whitelist() {
        let nft_address = deploy_nft();
        let nft = IArtistNFTDispatcher { contract_address: nft_address };
        
        set_caller_address(ARTIST());
        
        // Enable whitelist and add collector
        nft.enable_whitelist(true);
        nft.add_to_whitelist(COLLECTOR());
        
        assert(nft.is_whitelisted(COLLECTOR()), 'Not whitelisted');
        assert(nft.is_whitelist_enabled(), 'Whitelist not enabled');
    }

    #[test]
    fn test_whitelist_mint() {
        let nft_address = deploy_nft();
        let nft = IArtistNFTDispatcher { contract_address: nft_address };
        let erc721 = IERC721Dispatcher { contract_address: nft_address };
        
        set_caller_address(ARTIST());
        nft.enable_whitelist(true);
        nft.add_to_whitelist(COLLECTOR());
        
        // Collector mints from whitelist
        set_caller_address(COLLECTOR());
        let token_id = nft.whitelist_mint(COLLECTOR());
        
        assert(token_id == 1, 'Wrong token ID');
        assert(erc721.owner_of(1) == COLLECTOR(), 'Wrong owner');
        
        // Check removed from whitelist after minting
        assert(!nft.is_whitelisted(COLLECTOR()), 'Still whitelisted');
    }

    #[test]
    #[should_panic(expected: ('Not whitelisted',))]
    fn test_whitelist_mint_unauthorized() {
        let nft_address = deploy_nft();
        let nft = IArtistNFTDispatcher { contract_address: nft_address };
        
        set_caller_address(ARTIST());
        nft.enable_whitelist(true);
        
        // Try to mint without being whitelisted
        set_caller_address(COLLECTOR());
        nft.whitelist_mint(COLLECTOR());
    }

    #[test]
    fn test_base_uri() {
        let nft_address = deploy_nft();
        let nft = IArtistNFTDispatcher { contract_address: nft_address };
        
        let uri = nft.get_base_uri();
        assert(uri == 'ipfs://QmTest', 'Wrong base URI');
        
        set_caller_address(ARTIST());
        nft.set_base_uri('ipfs://QmNewHash');
        
        assert(nft.get_base_uri() == 'ipfs://QmNewHash', 'URI not updated');
    }
}

// ========================================
// MARKETPLACE TESTS
// ========================================

#[cfg(test)]
mod marketplace_tests {
    use super::super::ClaudExpressMarketplace;
    use starknet::{ContractAddress, contract_address_const};
    use starknet::testing::{set_caller_address, set_block_timestamp};

    fn PLATFORM() -> ContractAddress {
        contract_address_const::<'platform'>()
    }

    fn ARTIST() -> ContractAddress {
        contract_address_const::<'artist'>()
    }

    fn BUYER() -> ContractAddress {
        contract_address_const::<'buyer'>()
    }

    fn NFT_CONTRACT() -> ContractAddress {
        contract_address_const::<'nft'>()
    }

    fn PAYMENT_TOKEN() -> ContractAddress {
        contract_address_const::<'eth'>()
    }

    fn deploy_marketplace() -> ContractAddress {
        let platform_fee: u256 = 250; // 2.5%
        
        let mut constructor_args = array![
            PLATFORM().into(),
            PLATFORM().into(),
            platform_fee.low.into(),
            platform_fee.high.into(),
            PAYMENT_TOKEN().into(),
        ];
        
        starknet::deploy_syscall(
            ClaudExpressMarketplace::TEST_CLASS_HASH.try_into().unwrap(),
            0,
            constructor_args.span(),
            false
        ).unwrap()
    }

    #[test]
    fn test_list_nft() {
        let marketplace_address = deploy_marketplace();
        let marketplace = IMarketplaceDispatcher { contract_address: marketplace_address };
        
        set_caller_address(ARTIST());
        
        let price: u256 = 1_000_000_000_000_000_000; // 1 ETH
        
        marketplace.list_nft(
            NFT_CONTRACT(),
            1,
            price,
            PAYMENT_TOKEN()
        );
        
        let listing = marketplace.get_listing(NFT_CONTRACT(), 1);
        assert(listing.seller == ARTIST(), 'Wrong seller');
        assert(listing.price == price, 'Wrong price');
        assert(listing.is_active, 'Not active');
    }

    #[test]
    #[should_panic(expected: ('Price must be > 0',))]
    fn test_list_zero_price() {
        let marketplace_address = deploy_marketplace();
        let marketplace = IMarketplaceDispatcher { contract_address: marketplace_address };
        
        set_caller_address(ARTIST());
        
        marketplace.list_nft(NFT_CONTRACT(), 1, 0, PAYMENT_TOKEN());
    }

    #[test]
    fn test_update_listing_price() {
        let marketplace_address = deploy_marketplace();
        let marketplace = IMarketplaceDispatcher { contract_address: marketplace_address };
        
        set_caller_address(ARTIST());
        
        // List NFT
        marketplace.list_nft(NFT_CONTRACT(), 1, 1_000_000_000_000_000_000, PAYMENT_TOKEN());
        
        // Update price
        let new_price: u256 = 2_000_000_000_000_000_000; // 2 ETH
        marketplace.update_listing_price(NFT_CONTRACT(), 1, new_price);
        
        let listing = marketplace.get_listing(NFT_CONTRACT(), 1);
        assert(listing.price == new_price, 'Price not updated');
    }

    #[test]
    fn test_cancel_listing() {
        let marketplace_address = deploy_marketplace();
        let marketplace = IMarketplaceDispatcher { contract_address: marketplace_address };
        
        set_caller_address(ARTIST());
        
        marketplace.list_nft(NFT_CONTRACT(), 1, 1_000_000_000_000_000_000, PAYMENT_TOKEN());
        marketplace.cancel_listing(NFT_CONTRACT(), 1);
        
        let listing = marketplace.get_listing(NFT_CONTRACT(), 1);
        assert(!listing.is_active, 'Still active');
    }

    #[test]
    #[should_panic(expected: ('Not listing owner',))]
    fn test_cancel_unauthorized() {
        let marketplace_address = deploy_marketplace();
        let marketplace = IMarketplaceDispatcher { contract_address: marketplace_address };
        
        set_caller_address(ARTIST());
        marketplace.list_nft(NFT_CONTRACT(), 1, 1_000_000_000_000_000_000, PAYMENT_TOKEN());
        
        // Try to cancel as different user
        set_caller_address(BUYER());
        marketplace.cancel_listing(NFT_CONTRACT(), 1);
    }

    #[test]
    fn test_make_offer() {
        let marketplace_address = deploy_marketplace();
        let marketplace = IMarketplaceDispatcher { contract_address: marketplace_address };
        
        set_caller_address(BUYER());
        
        let offer_price: u256 = 800_000_000_000_000_000; // 0.8 ETH
        let duration: u64 = 604800; // 7 days
        
        marketplace.make_offer(NFT_CONTRACT(), 1, offer_price, duration);
        
        let offer = marketplace.get_offer(NFT_CONTRACT(), 1, BUYER());
        assert(offer.buyer == BUYER(), 'Wrong buyer');
        assert(offer.offer_price == offer_price, 'Wrong price');
        assert(offer.is_active, 'Not active');
    }

    #[test]
    fn test_cancel_offer() {
        let marketplace_address = deploy_marketplace();
        let marketplace = IMarketplaceDispatcher { contract_address: marketplace_address };
        
        set_caller_address(BUYER());
        
        marketplace.make_offer(NFT_CONTRACT(), 1, 800_000_000_000_000_000, 604800);
        marketplace.cancel_offer(NFT_CONTRACT(), 1);
        
        let offer = marketplace.get_offer(NFT_CONTRACT(), 1, BUYER());
        assert(!offer.is_active, 'Still active');
    }

    #[test]
    fn test_platform_fee_update() {
        let marketplace_address = deploy_marketplace();
        let marketplace = IMarketplaceDispatcher { contract_address: marketplace_address };
        
        set_caller_address(PLATFORM());
        
        let new_fee: u256 = 500; // 5%
        marketplace.set_platform_fee(new_fee);
    }

    #[test]
    #[should_panic(expected: ('Fee too high',))]
    fn test_platform_fee_too_high() {
        let marketplace_address = deploy_marketplace();
        let marketplace = IMarketplaceDispatcher { contract_address: marketplace_address };
        
        set_caller_address(PLATFORM());
        
        // Try to set 15% fee (should fail, max is 10%)
        marketplace.set_platform_fee(1500);
    }

    #[test]
    fn test_get_active_listings_count() {
        let marketplace_address = deploy_marketplace();
        let marketplace = IMarketplaceDispatcher { contract_address: marketplace_address };
        
        set_caller_address(ARTIST());
        
        // List 3 NFTs
        marketplace.list_nft(NFT_CONTRACT(), 1, 1_000_000_000_000_000_000, PAYMENT_TOKEN());
        marketplace.list_nft(NFT_CONTRACT(), 2, 2_000_000_000_000_000_000, PAYMENT_TOKEN());
        marketplace.list_nft(NFT_CONTRACT(), 3, 3_000_000_000_000_000_000, PAYMENT_TOKEN());
        
        assert(marketplace.get_active_listings_count() == 3, 'Wrong count');
    }
}

// ========================================
// GOVERNANCE TESTS
// ========================================

#[cfg(test)]
mod governance_tests {
    use super::super::ClaudExpressCommunityGov;
    use starknet::{ContractAddress, contract_address_const};
    use starknet::testing::{set_caller_address, set_block_timestamp};

    fn ADMIN() -> ContractAddress {
        contract_address_const::<'admin'>()
    }

    fn TOKEN_HOLDER() -> ContractAddress {
        contract_address_const::<'holder'>()
    }

    fn GOVERNANCE_TOKEN() -> ContractAddress {
        contract_address_const::<'gov_token'>()
    }

    fn TARGET_CONTRACT() -> ContractAddress {
        contract_address_const::<'target'>()
    }

    fn deploy_governance() -> ContractAddress {
        let mut constructor_args = array![
            GOVERNANCE_TOKEN().into(),
            ADMIN().into(),
        ];
        
        starknet::deploy_syscall(
            ClaudExpressCommunityGov::TEST_CLASS_HASH.try_into().unwrap(),
            0,
            constructor_args.span(),
            false
        ).unwrap()
    }

    #[test]
    fn test_create_proposal() {
        let gov_address = deploy_governance();
        let gov = IGovernanceDispatcher { contract_address: gov_address };
        
        set_caller_address(TOKEN_HOLDER());
        
        let proposal_id = gov.create_proposal(
            TARGET_CONTRACT(),
            'Lower royalty to 5%'
        );
        
        assert(proposal_id == 1, 'Wrong proposal ID');
        
        let proposal = gov.get_proposal(proposal_id);
        assert(proposal.proposer == TOKEN_HOLDER(), 'Wrong proposer');
        assert(proposal.target_contract == TARGET_CONTRACT(), 'Wrong target');
    }

    #[test]
    fn test_cast_vote() {
        let gov_address = deploy_governance();
        let gov = IGovernanceDispatcher { contract_address: gov_address };
        
        set_caller_address(TOKEN_HOLDER());
        
        let proposal_id = gov.create_proposal(TARGET_CONTRACT(), 'Test proposal');
        
        // Vote FOR
        gov.cast_vote(proposal_id, VoteType::For);
        
        let (has_voted, vote_type, weight) = gov.get_vote(proposal_id, TOKEN_HOLDER());
        assert(has_voted, 'Not voted');
        assert(vote_type == 'FOR', 'Wrong vote type');
    }

    #[test]
    #[should_panic(expected: ('Already voted',))]
    fn test_double_vote() {
        let gov_address = deploy_governance();
        let gov = IGovernanceDispatcher { contract_address: gov_address };
        
        set_caller_address(TOKEN_HOLDER());
        
        let proposal_id = gov.create_proposal(TARGET_CONTRACT(), 'Test');
        
        gov.cast_vote(proposal_id, VoteType::For);
        // Try to vote again
        gov.cast_vote(proposal_id, VoteType::Against);
    }

    #[test]
    fn test_proposal_states() {
        let gov_address = deploy_governance();
        let gov = IGovernanceDispatcher { contract_address: gov_address };
        
        set_caller_address(TOKEN_HOLDER());
        
        let proposal_id = gov.create_proposal(TARGET_CONTRACT(), 'Test');
        
        // Should be Active
        let state = gov.get_proposal_state(proposal_id);
        assert(state == 'ACTIVE', 'Wrong initial state');
    }

    #[test]
    fn test_queue_proposal() {
        let gov_address = deploy_governance();
        let gov = IGovernanceDispatcher { contract_address: gov_address };
        
        set_caller_address(TOKEN_HOLDER());
        
        let proposal_id = gov.create_proposal(TARGET_CONTRACT(), 'Test');
        
        // Vote and wait for voting period to end
        gov.cast_vote(proposal_id, VoteType::For);
        set_block_timestamp(604800); // 7 days later
        
        gov.queue_proposal(proposal_id);
        
        let state = gov.get_proposal_state(proposal_id);
        assert(state == 'QUEUED', 'Not queued');
    }

    #[test]
    fn test_cancel_proposal() {
        let gov_address = deploy_governance();
        let gov = IGovernanceDispatcher { contract_address: gov_address };
        
        set_caller_address(TOKEN_HOLDER());
        
        let proposal_id = gov.create_proposal(TARGET_CONTRACT(), 'Test');
        gov.cancel_proposal(proposal_id);
        
        let state = gov.get_proposal_state(proposal_id);
        assert(state == 'CANCELED', 'Not canceled');
    }

    #[test]
    fn test_set_voting_period() {
        let gov_address = deploy_governance();
        let gov = IGovernanceDispatcher { contract_address: gov_address };
        
        set_caller_address(ADMIN());
        
        let new_period: u64 = 1209600; // 14 days
        gov.set_voting_period(new_period);
    }

    #[test]
    #[should_panic(expected: ('Not admin',))]
    fn test_set_voting_period_unauthorized() {
        let gov_address = deploy_governance();
        let gov = IGovernanceDispatcher { contract_address: gov_address };
        
        set_caller_address(TOKEN_HOLDER());
        
        gov.set_voting_period(1209600);
    }

    #[test]
    fn test_set_quorum() {
        let gov_address = deploy_governance();
        let gov = IGovernanceDispatcher { contract_address: gov_address };
        
        set_caller_address(ADMIN());
        
        gov.set_quorum_percentage(1000); // 10%
    }

    #[test]
    #[should_panic(expected: ('Invalid percentage',))]
    fn test_set_quorum_too_high() {
        let gov_address = deploy_governance();
        let gov = IGovernanceDispatcher { contract_address: gov_address };
        
        set_caller_address(ADMIN());
        
        // Try to set 150% quorum
        gov.set_quorum_percentage(15000);
    }
}

// ========================================
// INTEGRATION TESTS
// ========================================

#[cfg(test)]
mod integration_tests {
    use starknet::testing::{set_caller_address, set_block_timestamp};

    #[test]
    fn test_full_nft_sale_flow() {
        // Deploy all contracts
        let token = deploy_governance_token();
        let nft = deploy_artist_nft();
        let marketplace = deploy_marketplace();
        let payment_token = deploy_mock_erc20();
        
        set_caller_address(ARTIST());
        
        // 1. Artist mints NFT
        let token_id = nft.mint_and_approve(ARTIST(), marketplace);
        assert(token_id == 1, 'Mint failed');
        
        // 2. Artist lists NFT
        let price: u256 = 1_000_000_000_000_000_000; // 1 ETH
        marketplace.list_nft(nft.contract_address, token_id, price, payment_token);
        
        // 3. Buyer approves payment
        set_caller_address(BUYER());
        payment_token.approve(marketplace.contract_address, price);
        
        // 4. Buyer purchases
        marketplace.buy_nft(nft.contract_address, token_id);
        
        // 5. Verify ownership transferred
        assert(nft.owner_of(token_id) == BUYER(), 'NFT not transferred');
        
        // 6. Verify listing deactivated
        let listing = marketplace.get_listing(nft.contract_address, token_id);
        assert(!listing.is_active, 'Listing still active');
    }

    #[test]
    fn test_governance_proposal_lifecycle() {
        let token = deploy_governance_token();
        let governance = deploy_governance();
        let nft = deploy_artist_nft();
        
        set_caller_address(OWNER());
        
        // Transfer tokens to voters
        token.transfer(VOTER1(), 10_000_000_000_000_000_000_000); // 10k tokens
        token.transfer(VOTER2(), 5_000_000_000_000_000_000_000);  // 5k tokens
        
        // 1. Create proposal to change royalty
        set_caller_address(VOTER1());
        let proposal_id = governance.create_proposal(
            nft.contract_address,
            'Change royalty to 5%'
        );
        
        // 2. Cast votes
        governance.cast_vote(proposal_id, VoteType::For);
        
        set_caller_address(VOTER2());
        governance.cast_vote(proposal_id, VoteType::For);
        
        // 3. Wait for voting period
        set_block_timestamp(604800); // 7 days
        
        // 4. Check proposal succeeded
        let state = governance.get_proposal_state(proposal_id);
        assert(state == 'SUCCEEDED', 'Proposal not succeeded');
        
        // 5. Queue proposal
        governance.queue_proposal(proposal_id);
        assert(governance.get_proposal_state(proposal_id) == 'QUEUED', 'Not queued');
        
        // 6. Wait for timelock
        set_block_timestamp(604800 + 172800); // +2 days
        
        // 7. Execute proposal
        governance.execute_proposal(proposal_id);
        assert(governance.get_proposal_state(proposal_id) == 'EXECUTED', 'Not executed');
    }

    #[test]
    fn test_royalty_enforcement_on_resale() {
        let nft = deploy_artist_nft();
        let marketplace = deploy_marketplace();
        let payment_token = deploy_mock_erc20();
        
        // Initial sale
        set_caller_address(ARTIST());
        let token_id = nft.mint_and_approve(ARTIST(), marketplace);
        marketplace.list_nft(nft.contract_address, token_id, 1_000_000_000_000_000_000, payment_token);
        
        set_caller_address(BUYER1());
        payment_token.mint(BUYER1(), 10_000_000_000_000_000_000); // Give buyer 10 ETH
        payment_token.approve(marketplace.contract_address, 1_000_000_000_000_000_000);
        marketplace.buy_nft(nft.contract_address, token_id);
        
        // Resale by first buyer
        set_caller_address(BUYER1());
        nft.approve(marketplace.contract_address, token_id);
        marketplace.list_nft(nft.contract_address, token_id, 2_000_000_000_000_000_000, payment_token);
        
        // Second buyer purchases
        set_caller_address(BUYER2());
        payment_token.mint(BUYER2(), 10_000_000_000_000_000_000);
        payment_token.approve(marketplace.contract_address, 2_000_000_000_000_000_000);
        
        let artist_balance_before = payment_token.balance_of(ARTIST());
        
        marketplace.buy_nft(nft.contract_address, token_id);
        
        // Verify artist received royalty
        let artist_balance_after = payment_token.balance_of(ARTIST());
        let royalty_received = artist_balance_after - artist_balance_before;
        
        // Should be 10% of 2 ETH = 0.2 ETH
        assert(royalty_received == 200_000_000_000_000_000, 'Wrong royalty amount');
        
        // Verify new owner
        assert(nft.owner_of(token_id) == BUYER2(), 'Ownership not transferred');
    }

    #[test]
    fn test_whitelist_mint_with_token_holders() {
        let token = deploy_governance_token();
        let nft = deploy_artist_nft();
        
        set_caller_address(OWNER());
        
        // Transfer governance tokens to collector
        token.transfer(COLLECTOR(), 1_000_000_000_000_000_000_000);
        
        // Enable whitelist and add token holder
        nft.enable_whitelist(true);
        nft.add_to_whitelist(COLLECTOR());
        
        // Token holder mints
        set_caller_address(COLLECTOR());
        let token_id = nft.whitelist_mint(COLLECTOR());
        
        assert(token_id == 1, 'Mint failed');
        assert(nft.owner_of(token_id) == COLLECTOR(), 'Wrong owner');
        assert(!nft.is_whitelisted(COLLECTOR()), 'Not removed from whitelist');
    }

    #[test]
    fn test_offer_acceptance_flow() {
        let nft = deploy_artist_nft();
        let marketplace = deploy_marketplace();
        let payment_token = deploy_mock_erc20();
        
        // Artist mints but doesn't list
        set_caller_address(ARTIST());
        let token_id = nft.mint(ARTIST());
        nft.approve(marketplace.contract_address, token_id);
        
        // Buyer makes offer
        set_caller_address(BUYER());
        payment_token.mint(BUYER(), 10_000_000_000_000_000_000);
        payment_token.approve(marketplace.contract_address, 800_000_000_000_000_000);
        marketplace.make_offer(nft.contract_address, token_id, 800_000_000_000_000_000, 604800);
        
        // Artist accepts offer
        set_caller_address(ARTIST());
        let artist_balance_before = payment_token.balance_of(ARTIST());
        
        marketplace.accept_offer(nft.contract_address, token_id, BUYER());
        
        // Verify payment and transfer
        assert(nft.owner_of(token_id) == BUYER(), 'NFT not transferred');
        
        let artist_balance_after = payment_token.balance_of(ARTIST());
        let payment_received = artist_balance_after - artist_balance_before;
        
        // Should receive offer price minus fees
        // 0.8 ETH - 10% royalty - 2.5% platform fee = ~0.7 ETH
        assert(payment_received > 600_000_000_000_000_000, 'Payment too low');
    }

    #[test]
    fn test_multiple_listings_and_purchases() {
        let nft = deploy_artist_nft();
        let marketplace = deploy_marketplace();
        let payment_token = deploy_mock_erc20();
        
        set_caller_address(ARTIST());
        
        // Mint and list 5 NFTs
        let mut i: u256 = 0;
        loop {
            if i >= 5 {
                break;
            }
            
            let token_id = nft.mint_and_approve(ARTIST(), marketplace);
            let price = (i + 1) * 1_000_000_000_000_000_000; // 1, 2, 3, 4, 5 ETH
            marketplace.list_nft(nft.contract_address, token_id, price, payment_token);
            
            i += 1;
        };
        
        // Verify all listings
        assert(marketplace.get_active_listings_count() == 5, 'Wrong listing count');
        
        // Buy all NFTs
        set_caller_address(BUYER());
        payment_token.mint(BUYER(), 100_000_000_000_000_000_000); // 100 ETH
        payment_token.approve(marketplace.contract_address, 100_000_000_000_000_000_000);
        
        let mut token_id: u256 = 1;
        loop {
            if token_id > 5 {
                break;
            }
            
            marketplace.buy_nft(nft.contract_address, token_id);
            assert(nft.owner_of(token_id) == BUYER(), 'Purchase failed');
            
            token_id += 1;
        };
        
        // Verify buyer owns all
        assert(nft.balance_of(BUYER()) == 5, 'Wrong balance');
    }
}

// ========================================
// MOCK ERC20 FOR TESTING
// ========================================

#[starknet::contract]
mod MockERC20 {
    use openzeppelin::token::erc20::{ERC20Component, ERC20HooksEmptyImpl};
    use starknet::ContractAddress;

    component!(path: ERC20Component, storage: erc20, event: ERC20Event);

    #[abi(embed_v0)]
    impl ERC20Impl = ERC20Component::ERC20Impl<ContractState>;
    impl ERC20InternalImpl = ERC20Component::InternalImpl<ContractState>;

    #[storage]
    struct Storage {
        #[substorage(v0)]
        erc20: ERC20Component::Storage,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    enum Event {
        #[flat]
        ERC20Event: ERC20Component::Event,
    }

    #[constructor]
    fn constructor(ref self: ContractState) {
        self.erc20.initializer("Mock ETH", "mETH");
    }

    #[external(v0)]
    fn mint(ref self: ContractState, recipient: ContractAddress, amount: u256) {
        self.erc20._mint(recipient, amount);
    }
}

// ========================================
// TEST UTILITIES
// ========================================

fn VOTER1() -> ContractAddress {
    contract_address_const::<'voter1'>()
}

fn VOTER2() -> ContractAddress {
    contract_address_const::<'voter2'>()
}

fn BUYER1() -> ContractAddress {
    contract_address_const::<'buyer1'>()
}

fn BUYER2() -> ContractAddress {
    contract_address_const::<'buyer2'>()
}

fn deploy_mock_erc20() -> ContractAddress {
    starknet::deploy_syscall(
        MockERC20::TEST_CLASS_HASH.try_into().unwrap(),
        0,
        array![].span(),
        false
    ).unwrap()
}