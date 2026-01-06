#[starknet::contract]
mod ClaudExpressMarketplace {
    use starknet::{ContractAddress, get_caller_address, get_contract_address};
    use openzeppelin::token::erc20::interface::{IERC20Dispatcher, IERC20DispatcherTrait};
    use openzeppelin::token::erc721::interface::{IERC721Dispatcher, IERC721DispatcherTrait};

    #[storage]
    struct Storage {
        // Platform fee recipient and percentage
        platform_fee_recipient: ContractAddress,
        platform_fee_percentage: u256, // Basis points (e.g., 250 = 2.5%)
        // Listing storage: (nft_contract, token_id) => Listing
        listings: LegacyMap<(ContractAddress, u256), Listing>,
        listing_exists: LegacyMap<(ContractAddress, u256), bool>,
        // Active listings array for enumeration
        active_listings_count: u256,
        active_listing_ids: LegacyMap<u256, (ContractAddress, u256)>,
        // Offer storage: (nft_contract, token_id, buyer) => Offer
        offers: LegacyMap<(ContractAddress, u256, ContractAddress), Offer>,
        offer_exists: LegacyMap<(ContractAddress, u256, ContractAddress), bool>,
        // Payment token (e.g., ETH, STRK, or stablecoin)
        accepted_payment_token: ContractAddress,
        // Admin
        admin: ContractAddress,
    }

    #[derive(Drop, Serde, Copy, starknet::Store)]
    struct Listing {
        seller: ContractAddress,
        nft_contract: ContractAddress,
        token_id: u256,
        price: u256,
        payment_token: ContractAddress,
        is_active: bool,
        listed_at: u64,
    }

    #[derive(Drop, Serde, Copy, starknet::Store)]
    struct Offer {
        buyer: ContractAddress,
        nft_contract: ContractAddress,
        token_id: u256,
        offer_price: u256,
        payment_token: ContractAddress,
        expires_at: u64,
        is_active: bool,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    enum Event {
        NFTListed: NFTListed,
        NFTSold: NFTSold,
        ListingCanceled: ListingCanceled,
        ListingUpdated: ListingUpdated,
        OfferMade: OfferMade,
        OfferAccepted: OfferAccepted,
        OfferCanceled: OfferCanceled,
        PlatformFeeUpdated: PlatformFeeUpdated,
    }

    #[derive(Drop, starknet::Event)]
    struct NFTListed {
        #[key]
        nft_contract: ContractAddress,
        #[key]
        token_id: u256,
        seller: ContractAddress,
        price: u256,
        payment_token: ContractAddress,
    }

    #[derive(Drop, starknet::Event)]
    struct NFTSold {
        #[key]
        nft_contract: ContractAddress,
        #[key]
        token_id: u256,
        seller: ContractAddress,
        buyer: ContractAddress,
        price: u256,
        royalty_amount: u256,
        platform_fee: u256,
    }

    #[derive(Drop, starknet::Event)]
    struct ListingCanceled {
        #[key]
        nft_contract: ContractAddress,
        #[key]
        token_id: u256,
        seller: ContractAddress,
    }

    #[derive(Drop, starknet::Event)]
    struct ListingUpdated {
        #[key]
        nft_contract: ContractAddress,
        #[key]
        token_id: u256,
        old_price: u256,
        new_price: u256,
    }

    #[derive(Drop, starknet::Event)]
    struct OfferMade {
        #[key]
        nft_contract: ContractAddress,
        #[key]
        token_id: u256,
        buyer: ContractAddress,
        offer_price: u256,
        expires_at: u64,
    }

    #[derive(Drop, starknet::Event)]
    struct OfferAccepted {
        #[key]
        nft_contract: ContractAddress,
        #[key]
        token_id: u256,
        seller: ContractAddress,
        buyer: ContractAddress,
        price: u256,
    }

    #[derive(Drop, starknet::Event)]
    struct OfferCanceled {
        #[key]
        nft_contract: ContractAddress,
        #[key]
        token_id: u256,
        buyer: ContractAddress,
    }

    #[derive(Drop, starknet::Event)]
    struct PlatformFeeUpdated {
        old_fee: u256,
        new_fee: u256,
    }

    #[constructor]
    fn constructor(
        ref self: ContractState,
        admin: ContractAddress,
        platform_fee_recipient: ContractAddress,
        platform_fee_percentage: u256,
        accepted_payment_token: ContractAddress,
    ) {
        assert(platform_fee_percentage <= 1000, 'Platform fee too high'); // Max 10%
        
        self.admin.write(admin);
        self.platform_fee_recipient.write(platform_fee_recipient);
        self.platform_fee_percentage.write(platform_fee_percentage);
        self.accepted_payment_token.write(accepted_payment_token);
        self.active_listings_count.write(0);
    }

    #[abi(embed_v0)]
    impl MarketplaceImpl of super::IMarketplace<ContractState> {
        // ============ LISTING FUNCTIONS ============
        
        fn list_nft(
            ref self: ContractState,
            nft_contract: ContractAddress,
            token_id: u256,
            price: u256,
            payment_token: ContractAddress,
        ) {
            let seller = get_caller_address();
            let marketplace = get_contract_address();
            
            // Validate inputs
            assert(price > 0, 'Price must be > 0');
            assert(
                payment_token == self.accepted_payment_token.read(),
                'Invalid payment token'
            );
            
            // Check NFT ownership
            let nft = IERC721Dispatcher { contract_address: nft_contract };
            let owner = nft.owner_of(token_id);
            assert(owner == seller, 'Not NFT owner');
            
            // Check approval
            let approved = nft.get_approved(token_id);
            let is_approved_for_all = nft.is_approved_for_all(seller, marketplace);
            assert(
                approved == marketplace || is_approved_for_all,
                'Marketplace not approved'
            );
            
            // Create listing
            let listing = Listing {
                seller,
                nft_contract,
                token_id,
                price,
                payment_token,
                is_active: true,
                listed_at: starknet::get_block_timestamp(),
            };
            
            self.listings.write((nft_contract, token_id), listing);
            self.listing_exists.write((nft_contract, token_id), true);
            
            // Add to active listings
            let listing_index = self.active_listings_count.read();
            self.active_listing_ids.write(listing_index, (nft_contract, token_id));
            self.active_listings_count.write(listing_index + 1);
            
            self.emit(NFTListed {
                nft_contract,
                token_id,
                seller,
                price,
                payment_token,
            });
        }

        fn buy_nft(
            ref self: ContractState,
            nft_contract: ContractAddress,
            token_id: u256,
        ) {
            let buyer = get_caller_address();
            let marketplace = get_contract_address();
            
            // Load listing
            let mut listing = self.listings.read((nft_contract, token_id));
            assert(self.listing_exists.read((nft_contract, token_id)), 'Listing not found');
            assert(listing.is_active, 'Listing not active');
            
            let price = listing.price;
            let seller = listing.seller;
            
            // Get royalty info
            let (royalty_recipient, royalty_amount) = self._get_royalty_info(
                nft_contract,
                token_id,
                price
            );
            
            // Calculate platform fee
            let platform_fee = (price * self.platform_fee_percentage.read()) / 10000;
            
            // Calculate seller proceeds
            let seller_proceeds = price - royalty_amount - platform_fee;
            
            // Transfer payment token from buyer
            let payment_token = IERC20Dispatcher { 
                contract_address: listing.payment_token 
            };
            
            // Transfer to seller
            let success1 = payment_token.transfer_from(buyer, seller, seller_proceeds);
            assert(success1, 'Seller payment failed');
            
            // Transfer royalty (if any)
            if royalty_amount > 0 && !royalty_recipient.is_zero() {
                let success2 = payment_token.transfer_from(
                    buyer, 
                    royalty_recipient, 
                    royalty_amount
                );
                assert(success2, 'Royalty payment failed');
            }
            
            // Transfer platform fee
            if platform_fee > 0 {
                let platform_recipient = self.platform_fee_recipient.read();
                let success3 = payment_token.transfer_from(
                    buyer,
                    platform_recipient,
                    platform_fee
                );
                assert(success3, 'Platform fee failed');
            }
            
            // Transfer NFT to buyer
            let nft = IERC721Dispatcher { contract_address: nft_contract };
            nft.transfer_from(seller, buyer, token_id);
            
            // Mark listing as inactive
            listing.is_active = false;
            self.listings.write((nft_contract, token_id), listing);
            
            self.emit(NFTSold {
                nft_contract,
                token_id,
                seller,
                buyer,
                price,
                royalty_amount,
                platform_fee,
            });
        }

        fn cancel_listing(
            ref self: ContractState,
            nft_contract: ContractAddress,
            token_id: u256,
        ) {
            let caller = get_caller_address();
            
            let mut listing = self.listings.read((nft_contract, token_id));
            assert(self.listing_exists.read((nft_contract, token_id)), 'Listing not found');
            assert(listing.seller == caller, 'Not listing owner');
            assert(listing.is_active, 'Already inactive');
            
            listing.is_active = false;
            self.listings.write((nft_contract, token_id), listing);
            
            self.emit(ListingCanceled {
                nft_contract,
                token_id,
                seller: caller,
            });
        }

        fn update_listing_price(
            ref self: ContractState,
            nft_contract: ContractAddress,
            token_id: u256,
            new_price: u256,
        ) {
            let caller = get_caller_address();
            assert(new_price > 0, 'Price must be > 0');
            
            let mut listing = self.listings.read((nft_contract, token_id));
            assert(self.listing_exists.read((nft_contract, token_id)), 'Listing not found');
            assert(listing.seller == caller, 'Not listing owner');
            assert(listing.is_active, 'Listing not active');
            
            let old_price = listing.price;
            listing.price = new_price;
            self.listings.write((nft_contract, token_id), listing);
            
            self.emit(ListingUpdated {
                nft_contract,
                token_id,
                old_price,
                new_price,
            });
        }

        // ============ OFFER FUNCTIONS ============
        
        fn make_offer(
            ref self: ContractState,
            nft_contract: ContractAddress,
            token_id: u256,
            offer_price: u256,
            duration: u64, // In seconds
        ) {
            let buyer = get_caller_address();
            assert(offer_price > 0, 'Offer must be > 0');
            
            let payment_token = self.accepted_payment_token.read();
            let expires_at = starknet::get_block_timestamp() + duration;
            
            let offer = Offer {
                buyer,
                nft_contract,
                token_id,
                offer_price,
                payment_token,
                expires_at,
                is_active: true,
            };
            
            self.offers.write((nft_contract, token_id, buyer), offer);
            self.offer_exists.write((nft_contract, token_id, buyer), true);
            
            self.emit(OfferMade {
                nft_contract,
                token_id,
                buyer,
                offer_price,
                expires_at,
            });
        }

        fn accept_offer(
            ref self: ContractState,
            nft_contract: ContractAddress,
            token_id: u256,
            buyer: ContractAddress,
        ) {
            let seller = get_caller_address();
            let marketplace = get_contract_address();
            
            // Verify NFT ownership
            let nft = IERC721Dispatcher { contract_address: nft_contract };
            assert(nft.owner_of(token_id) == seller, 'Not NFT owner');
            
            // Load offer
            let offer = self.offers.read((nft_contract, token_id, buyer));
            assert(self.offer_exists.read((nft_contract, token_id, buyer)), 'Offer not found');
            assert(offer.is_active, 'Offer not active');
            assert(
                starknet::get_block_timestamp() <= offer.expires_at,
                'Offer expired'
            );
            
            let price = offer.offer_price;
            
            // Get royalty info
            let (royalty_recipient, royalty_amount) = self._get_royalty_info(
                nft_contract,
                token_id,
                price
            );
            
            // Calculate fees
            let platform_fee = (price * self.platform_fee_percentage.read()) / 10000;
            let seller_proceeds = price - royalty_amount - platform_fee;
            
            // Process payments
            let payment_token = IERC20Dispatcher { contract_address: offer.payment_token };
            
            payment_token.transfer_from(buyer, seller, seller_proceeds);
            
            if royalty_amount > 0 && !royalty_recipient.is_zero() {
                payment_token.transfer_from(buyer, royalty_recipient, royalty_amount);
            }
            
            if platform_fee > 0 {
                payment_token.transfer_from(
                    buyer,
                    self.platform_fee_recipient.read(),
                    platform_fee
                );
            }
            
            // Transfer NFT
            nft.transfer_from(seller, buyer, token_id);
            
            // Deactivate offer and listing (if exists)
            self.offers.write(
                (nft_contract, token_id, buyer),
                Offer { is_active: false, ..offer }
            );
            
            if self.listing_exists.read((nft_contract, token_id)) {
                let mut listing = self.listings.read((nft_contract, token_id));
                listing.is_active = false;
                self.listings.write((nft_contract, token_id), listing);
            }
            
            self.emit(OfferAccepted {
                nft_contract,
                token_id,
                seller,
                buyer,
                price,
            });
        }

        fn cancel_offer(
            ref self: ContractState,
            nft_contract: ContractAddress,
            token_id: u256,
        ) {
            let buyer = get_caller_address();
            
            let mut offer = self.offers.read((nft_contract, token_id, buyer));
            assert(self.offer_exists.read((nft_contract, token_id, buyer)), 'Offer not found');
            assert(offer.is_active, 'Offer not active');
            
            offer.is_active = false;
            self.offers.write((nft_contract, token_id, buyer), offer);
            
            self.emit(OfferCanceled {
                nft_contract,
                token_id,
                buyer,
            });
        }

        // ============ VIEW FUNCTIONS ============
        
        fn get_listing(
            self: @ContractState,
            nft_contract: ContractAddress,
            token_id: u256,
        ) -> Listing {
            self.listings.read((nft_contract, token_id))
        }

        fn get_offer(
            self: @ContractState,
            nft_contract: ContractAddress,
            token_id: u256,
            buyer: ContractAddress,
        ) -> Offer {
            self.offers.read((nft_contract, token_id, buyer))
        }

        fn get_active_listings_count(self: @ContractState) -> u256 {
            self.active_listings_count.read()
        }

        // ============ ADMIN FUNCTIONS ============
        
        fn set_platform_fee(ref self: ContractState, new_fee: u256) {
            self._assert_admin();
            assert(new_fee <= 1000, 'Fee too high'); // Max 10%
            
            let old_fee = self.platform_fee_percentage.read();
            self.platform_fee_percentage.write(new_fee);
            
            self.emit(PlatformFeeUpdated { old_fee, new_fee });
        }

        fn set_platform_fee_recipient(
            ref self: ContractState,
            new_recipient: ContractAddress,
        ) {
            self._assert_admin();
            assert(!new_recipient.is_zero(), 'Invalid recipient');
            self.platform_fee_recipient.write(new_recipient);
        }
    }

    #[generate_trait]
    impl InternalImpl of InternalTrait {
        fn _get_royalty_info(
            self: @ContractState,
            nft_contract: ContractAddress,
            token_id: u256,
            sale_price: u256,
        ) -> (ContractAddress, u256) {
            // Call the NFT contract's royalty_info function
            // This is a simplified version - in production you'd use the actual interface
            let zero_address: ContractAddress = starknet::contract_address_const::<0>();
            (zero_address, 0)
        }

        fn _assert_admin(self: @ContractState) {
            let caller = get_caller_address();
            assert(caller == self.admin.read(), 'Not admin');
        }
    }
}

#[starknet::interface]
trait IMarketplace<TContractState> {
    // Listing functions
    fn list_nft(
        ref self: TContractState,
        nft_contract: ContractAddress,
        token_id: u256,
        price: u256,
        payment_token: ContractAddress,
    );
    fn buy_nft(
        ref self: TContractState,
        nft_contract: ContractAddress,
        token_id: u256,
    );
    fn cancel_listing(
        ref self: TContractState,
        nft_contract: ContractAddress,
        token_id: u256,
    );
    fn update_listing_price(
        ref self: TContractState,
        nft_contract: ContractAddress,
        token_id: u256,
        new_price: u256,
    );
    
    // Offer functions
    fn make_offer(
        ref self: TContractState,
        nft_contract: ContractAddress,
        token_id: u256,
        offer_price: u256,
        duration: u64,
    );
    fn accept_offer(
        ref self: TContractState,
        nft_contract: ContractAddress,
        token_id: u256,
        buyer: ContractAddress,
    );
    fn cancel_offer(
        ref self: TContractState,
        nft_contract: ContractAddress,
        token_id: u256,
    );
    
    // View functions
    fn get_listing(
        self: @TContractState,
        nft_contract: ContractAddress,
        token_id: u256,
    ) -> Listing;
    fn get_offer(
        self: @TContractState,
        nft_contract: ContractAddress,
        token_id: u256,
        buyer: ContractAddress,
    ) -> Offer;
    fn get_active_listings_count(self: @TContractState) -> u256;
    
    // Admin functions
    fn set_platform_fee(ref self: TContractState, new_fee: u256);
    fn set_platform_fee_recipient(
        ref self: TContractState,
        new_recipient: ContractAddress,
    );
}

use ClaudExpressMarketplace::{Listing, Offer};