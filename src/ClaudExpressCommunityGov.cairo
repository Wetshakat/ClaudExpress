#[starknet::contract]
mod ClaudExpressCommunityGov {
    use starknet::{ContractAddress, get_caller_address, get_block_timestamp, ClassHash};
    use core::array::ArrayTrait;

    #[storage]
    struct Storage {
        // Governance token contract
        governance_token: ContractAddress,
        // Proposal storage
        proposal_count: u256,
        proposals: LegacyMap<u256, Proposal>,
        // Voting records: (proposal_id, voter) => Vote
        votes: LegacyMap<(u256, ContractAddress), Vote>,
        has_voted: LegacyMap<(u256, ContractAddress), bool>,
        // Governance parameters
        voting_period: u64, // In seconds (e.g., 7 days)
        timelock_period: u64, // In seconds (e.g., 2 days)
        quorum_percentage: u256, // Basis points (e.g., 500 = 5%)
        // Timelock queue: proposal_id => execution_time
        execution_time: LegacyMap<u256, u64>,
        // Admin
        admin: ContractAddress,
    }

    #[derive(Drop, Serde, Copy, starknet::Store)]
    struct Proposal {
        id: u256,
        proposer: ContractAddress,
        target_contract: ContractAddress,
        description: felt252,
        voting_starts: u64,
        voting_ends: u64,
        for_votes: u256,
        against_votes: u256,
        abstain_votes: u256,
        executed: bool,
        canceled: bool,
        snapshot_timestamp: u64, // For vote weight calculation
    }

    #[derive(Drop, Serde, Copy, starknet::Store, PartialEq)]
    enum VoteType {
        Against: (),
        For: (),
        Abstain: (),
    }

    #[derive(Drop, Serde, Copy, starknet::Store)]
    struct Vote {
        vote_type: VoteType,
        weight: u256,
    }

    #[derive(Drop, Serde, Copy, PartialEq)]
    enum ProposalState {
        Pending: (),
        Active: (),
        Defeated: (),
        Succeeded: (),
        Queued: (),
        Executed: (),
        Canceled: (),
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    enum Event {
        ProposalCreated: ProposalCreated,
        VoteCast: VoteCast,
        ProposalQueued: ProposalQueued,
        ProposalExecuted: ProposalExecuted,
        ProposalCanceled: ProposalCanceled,
    }

    #[derive(Drop, starknet::Event)]
    struct ProposalCreated {
        #[key]
        proposal_id: u256,
        proposer: ContractAddress,
        target_contract: ContractAddress,
        description: felt252,
        voting_starts: u64,
        voting_ends: u64,
    }

    #[derive(Drop, starknet::Event)]
    struct VoteCast {
        #[key]
        proposal_id: u256,
        #[key]
        voter: ContractAddress,
        vote_type: felt252,
        weight: u256,
    }

    #[derive(Drop, starknet::Event)]
    struct ProposalQueued {
        #[key]
        proposal_id: u256,
        execution_time: u64,
    }

    #[derive(Drop, starknet::Event)]
    struct ProposalExecuted {
        #[key]
        proposal_id: u256,
    }

    #[derive(Drop, starknet::Event)]
    struct ProposalCanceled {
        #[key]
        proposal_id: u256,
    }

    #[constructor]
    fn constructor(
        ref self: ContractState,
        governance_token: ContractAddress,
        admin: ContractAddress,
    ) {
        self.governance_token.write(governance_token);
        self.admin.write(admin);
        
        // Default parameters
        self.voting_period.write(604800); // 7 days
        self.timelock_period.write(172800); // 2 days
        self.quorum_percentage.write(500); // 5%
        
        self.proposal_count.write(0);
    }

    #[abi(embed_v0)]
    impl GovernanceImpl of super::IGovernance<ContractState> {
        fn create_proposal(
            ref self: ContractState,
            target_contract: ContractAddress,
            description: felt252,
        ) -> u256 {
            let proposer = get_caller_address();
            let current_time = get_block_timestamp();
            
            // Create new proposal
            let proposal_id = self.proposal_count.read() + 1;
            let voting_starts = current_time;
            let voting_ends = current_time + self.voting_period.read();
            
            let proposal = Proposal {
                id: proposal_id,
                proposer,
                target_contract,
                description,
                voting_starts,
                voting_ends,
                for_votes: 0,
                against_votes: 0,
                abstain_votes: 0,
                executed: false,
                canceled: false,
                snapshot_timestamp: current_time,
            };
            
            self.proposals.write(proposal_id, proposal);
            self.proposal_count.write(proposal_id);
            
            self.emit(ProposalCreated {
                proposal_id,
                proposer,
                target_contract,
                description,
                voting_starts,
                voting_ends,
            });
            
            proposal_id
        }

        fn cast_vote(
            ref self: ContractState,
            proposal_id: u256,
            vote_type: VoteType,
        ) {
            let voter = get_caller_address();
            let current_time = get_block_timestamp();
            
            // Load proposal
            let mut proposal = self.proposals.read(proposal_id);
            
            // Validate voting period
            assert(current_time >= proposal.voting_starts, 'Voting not started');
            assert(current_time <= proposal.voting_ends, 'Voting ended');
            assert(!proposal.canceled, 'Proposal canceled');
            
            // Check if already voted
            assert(!self.has_voted.read((proposal_id, voter)), 'Already voted');
            
            // Get voting weight from governance token at snapshot
            let weight = self._get_voting_power_at(voter, proposal.snapshot_timestamp);
            assert(weight > 0, 'No voting power');
            
            // Record vote
            let vote = Vote { vote_type, weight };
            self.votes.write((proposal_id, voter), vote);
            self.has_voted.write((proposal_id, voter), true);
            
            // Update vote tallies
            if vote_type == VoteType::For {
                proposal.for_votes += weight;
            } else if vote_type == VoteType::Against {
                proposal.against_votes += weight;
            } else {
                proposal.abstain_votes += weight;
            }
            
            self.proposals.write(proposal_id, proposal);
            
            let vote_type_felt = if vote_type == VoteType::For {
                'FOR'
            } else if vote_type == VoteType::Against {
                'AGAINST'
            } else {
                'ABSTAIN'
            };
            
            self.emit(VoteCast {
                proposal_id,
                voter,
                vote_type: vote_type_felt,
                weight,
            });
        }

        fn queue_proposal(ref self: ContractState, proposal_id: u256) {
            let current_time = get_block_timestamp();
            let proposal = self.proposals.read(proposal_id);
            
            // Validate proposal state
            assert(!proposal.executed, 'Already executed');
            assert(!proposal.canceled, 'Proposal canceled');
            assert(current_time > proposal.voting_ends, 'Voting not ended');
            
            // Check if proposal succeeded
            let state = self._get_proposal_state(proposal_id);
            assert(state == ProposalState::Succeeded, 'Proposal not succeeded');
            
            // Queue for execution after timelock
            let execution_time = current_time + self.timelock_period.read();
            self.execution_time.write(proposal_id, execution_time);
            
            self.emit(ProposalQueued {
                proposal_id,
                execution_time,
            });
        }

        fn execute_proposal(ref self: ContractState, proposal_id: u256) {
            let current_time = get_block_timestamp();
            let mut proposal = self.proposals.read(proposal_id);
            let execution_time = self.execution_time.read(proposal_id);
            
            // Validate execution conditions
            assert(!proposal.executed, 'Already executed');
            assert(!proposal.canceled, 'Proposal canceled');
            assert(execution_time > 0, 'Not queued');
            assert(current_time >= execution_time, 'Timelock not passed');
            
            // Mark as executed
            proposal.executed = true;
            self.proposals.write(proposal_id, proposal);
            
            // In production, this would execute the actual call to target_contract
            // using starknet::call_contract_syscall
            
            self.emit(ProposalExecuted { proposal_id });
        }

        fn cancel_proposal(ref self: ContractState, proposal_id: u256) {
            let caller = get_caller_address();
            let mut proposal = self.proposals.read(proposal_id);
            
            // Only proposer or admin can cancel
            assert(
                caller == proposal.proposer || caller == self.admin.read(),
                'Not authorized'
            );
            assert(!proposal.executed, 'Already executed');
            
            proposal.canceled = true;
            self.proposals.write(proposal_id, proposal);
            
            self.emit(ProposalCanceled { proposal_id });
        }

        fn get_proposal(self: @ContractState, proposal_id: u256) -> Proposal {
            self.proposals.read(proposal_id)
        }

        fn get_proposal_state(self: @ContractState, proposal_id: u256) -> felt252 {
            let state = self._get_proposal_state(proposal_id);
            
            if state == ProposalState::Pending {
                'PENDING'
            } else if state == ProposalState::Active {
                'ACTIVE'
            } else if state == ProposalState::Defeated {
                'DEFEATED'
            } else if state == ProposalState::Succeeded {
                'SUCCEEDED'
            } else if state == ProposalState::Queued {
                'QUEUED'
            } else if state == ProposalState::Executed {
                'EXECUTED'
            } else {
                'CANCELED'
            }
        }

        fn get_vote(
            self: @ContractState,
            proposal_id: u256,
            voter: ContractAddress,
        ) -> (bool, felt252, u256) {
            let has_voted = self.has_voted.read((proposal_id, voter));
            if !has_voted {
                return (false, '', 0);
            }
            
            let vote = self.votes.read((proposal_id, voter));
            let vote_type_felt = if vote.vote_type == VoteType::For {
                'FOR'
            } else if vote.vote_type == VoteType::Against {
                'AGAINST'
            } else {
                'ABSTAIN'
            };
            
            (true, vote_type_felt, vote.weight)
        }

        fn set_voting_period(ref self: ContractState, period: u64) {
            self._assert_admin();
            self.voting_period.write(period);
        }

        fn set_timelock_period(ref self: ContractState, period: u64) {
            self._assert_admin();
            self.timelock_period.write(period);
        }

        fn set_quorum_percentage(ref self: ContractState, percentage: u256) {
            self._assert_admin();
            assert(percentage <= 10000, 'Invalid percentage');
            self.quorum_percentage.write(percentage);
        }
    }

    #[generate_trait]
    impl InternalImpl of InternalTrait {
        fn _get_proposal_state(self: @ContractState, proposal_id: u256) -> ProposalState {
            let proposal = self.proposals.read(proposal_id);
            let current_time = get_block_timestamp();
            
            if proposal.canceled {
                return ProposalState::Canceled;
            }
            
            if proposal.executed {
                return ProposalState::Executed;
            }
            
            if self.execution_time.read(proposal_id) > 0 {
                return ProposalState::Queued;
            }
            
            if current_time < proposal.voting_starts {
                return ProposalState::Pending;
            }
            
            if current_time <= proposal.voting_ends {
                return ProposalState::Active;
            }
            
            // Check if succeeded or defeated
            let total_votes = proposal.for_votes + proposal.against_votes + proposal.abstain_votes;
            let total_supply = self._get_total_supply();
            let quorum = (total_supply * self.quorum_percentage.read()) / 10000;
            
            if total_votes < quorum {
                return ProposalState::Defeated;
            }
            
            if proposal.for_votes > proposal.against_votes {
                ProposalState::Succeeded
            } else {
                ProposalState::Defeated
            }
        }

        fn _get_voting_power_at(
            self: @ContractState,
            account: ContractAddress,
            timestamp: u64,
        ) -> u256 {
            // This would call the governance token contract
            // Simplified implementation
            100 // Placeholder
        }

        fn _get_total_supply(self: @ContractState) -> u256 {
            // This would call the governance token contract
            // Simplified implementation
            100000000 // Placeholder
        }

        fn _assert_admin(self: @ContractState) {
            let caller = get_caller_address();
            assert(caller == self.admin.read(), 'Not admin');
        }
    }
}

#[starknet::interface]
trait IGovernance<TContractState> {
    fn create_proposal(
        ref self: TContractState,
        target_contract: ContractAddress,
        description: felt252,
    ) -> u256;
    fn cast_vote(
        ref self: TContractState,
        proposal_id: u256,
        vote_type: VoteType,
    );
    fn queue_proposal(ref self: TContractState, proposal_id: u256);
    fn execute_proposal(ref self: TContractState, proposal_id: u256);
    fn cancel_proposal(ref self: TContractState, proposal_id: u256);
    fn get_proposal(self: @TContractState, proposal_id: u256) -> Proposal;
    fn get_proposal_state(self: @TContractState, proposal_id: u256) -> felt252;
    fn get_vote(
        self: @TContractState,
        proposal_id: u256,
        voter: ContractAddress,
    ) -> (bool, felt252, u256);
    fn set_voting_period(ref self: TContractState, period: u64);
    fn set_timelock_period(ref self: TContractState, period: u64);
    fn set_quorum_percentage(ref self: TContractState, percentage: u256);
}

// Re-export VoteType for use in interface
use ClaudExpressCommunityGov::VoteType;