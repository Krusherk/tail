export const registryAbi = [
  {
    type: "function",
    name: "callers",
    stateMutability: "view",
    inputs: [{ name: "caller", type: "address" }],
    outputs: [
      { name: "pkHash", type: "bytes32" },
      { name: "bond", type: "uint128" },
      { name: "followerCount", type: "uint64" },
      { name: "registered", type: "bool" },
    ],
  },
  {
    type: "function",
    name: "minBond",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "canAcceptFollowers",
    stateMutability: "view",
    inputs: [{ name: "caller", type: "address" }],
    outputs: [{ type: "bool" }],
  },
  {
    type: "event",
    name: "CallerRegistered",
    inputs: [
      { name: "caller", type: "address", indexed: true },
      { name: "pkHash", type: "bytes32", indexed: false },
      { name: "bond", type: "uint256", indexed: false },
    ],
  },
  {
    type: "event",
    name: "BondDeposited",
    inputs: [
      { name: "caller", type: "address", indexed: true },
      { name: "amount", type: "uint256", indexed: false },
      { name: "bond", type: "uint256", indexed: false },
    ],
  },
  {
    type: "event",
    name: "BondWithdrawn",
    inputs: [
      { name: "caller", type: "address", indexed: true },
      { name: "amount", type: "uint256", indexed: false },
      { name: "bond", type: "uint256", indexed: false },
    ],
  },
  {
    type: "event",
    name: "LossCovered",
    inputs: [
      { name: "caller", type: "address", indexed: true },
      { name: "follower", type: "address", indexed: true },
      { name: "paid", type: "uint256", indexed: false },
      { name: "remainingBond", type: "uint256", indexed: false },
    ],
  },
] as const;

export const factoryAbi = [
  {
    type: "function",
    name: "vaultOf",
    stateMutability: "view",
    inputs: [{ name: "follower", type: "address" }],
    outputs: [{ type: "address" }],
  },
  {
    type: "function",
    name: "vaultsByCaller",
    stateMutability: "view",
    inputs: [{ name: "caller", type: "address" }],
    outputs: [{ type: "address[]" }],
  },
  {
    type: "event",
    name: "VaultCreated",
    inputs: [
      { name: "follower", type: "address", indexed: true },
      { name: "caller", type: "address", indexed: true },
      { name: "vault", type: "address", indexed: false },
    ],
  },
] as const;

export const vaultAbi = [
  { type: "function", name: "follower", stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
  { type: "function", name: "caller", stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
  { type: "function", name: "copying", stateMutability: "view", inputs: [], outputs: [{ type: "bool" }] },
  { type: "function", name: "costBasis", stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "highWaterMark", stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "lastNonce", stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "maxLossBps", stateMutability: "view", inputs: [], outputs: [{ type: "uint16" }] },
  { type: "function", name: "navUsdt", stateMutability: "nonpayable", inputs: [], outputs: [{ type: "uint256" }] },
  {
    type: "function",
    name: "execute",
    stateMutability: "nonpayable",
    inputs: [
      {
        name: "signal",
        type: "tuple",
        components: [
          { name: "caller", type: "address" },
          { name: "nonce", type: "uint256" },
          { name: "tokenIn", type: "address" },
          { name: "tokenOut", type: "address" },
          { name: "sizeBps", type: "uint16" },
          { name: "deadline", type: "uint64" },
          { name: "chainId", type: "uint256" },
        ],
      },
      { name: "publicKey", type: "bytes" },
      { name: "signature", type: "bytes" },
    ],
    outputs: [],
  },
  {
    type: "event",
    name: "Deposited",
    inputs: [
      { name: "amount", type: "uint256", indexed: false },
      { name: "costBasis", type: "uint256", indexed: false },
      { name: "highWaterMark", type: "uint256", indexed: false },
    ],
  },
  {
    type: "event",
    name: "Withdrawn",
    inputs: [
      { name: "amount", type: "uint256", indexed: false },
      { name: "feeCaller", type: "uint256", indexed: false },
      { name: "feeProtocol", type: "uint256", indexed: false },
    ],
  },
  {
    type: "event",
    name: "Copied",
    inputs: [
      { name: "nonce", type: "uint256", indexed: true },
      { name: "tokenIn", type: "address", indexed: false },
      { name: "tokenOut", type: "address", indexed: false },
      { name: "amountIn", type: "uint256", indexed: false },
      { name: "amountOut", type: "uint256", indexed: false },
    ],
  },
  {
    type: "event",
    name: "Skipped",
    inputs: [
      { name: "nonce", type: "uint256", indexed: true },
      { name: "reason", type: "bytes32", indexed: false },
    ],
  },
  {
    type: "event",
    name: "Settled",
    inputs: [
      { name: "nav", type: "uint256", indexed: false },
      { name: "lossPaid", type: "uint256", indexed: false },
      { name: "feeCaller", type: "uint256", indexed: false },
      { name: "feeProtocol", type: "uint256", indexed: false },
    ],
  },
  {
    type: "event",
    name: "Unfollowed",
    inputs: [
      { name: "paidToFollower", type: "uint256", indexed: false },
      { name: "lossPaid", type: "uint256", indexed: false },
      { name: "feeCaller", type: "uint256", indexed: false },
      { name: "feeProtocol", type: "uint256", indexed: false },
    ],
  },
] as const;

export const executorAbi = [
  {
    type: "function",
    name: "execute",
    stateMutability: "nonpayable",
    inputs: [
      { name: "vault", type: "address" },
      {
        name: "signal",
        type: "tuple",
        components: [
          { name: "caller", type: "address" },
          { name: "nonce", type: "uint256" },
          { name: "tokenIn", type: "address" },
          { name: "tokenOut", type: "address" },
          { name: "sizeBps", type: "uint16" },
          { name: "deadline", type: "uint64" },
          { name: "chainId", type: "uint256" },
        ],
      },
      { name: "publicKey", type: "bytes" },
      { name: "signature", type: "bytes" },
    ],
    outputs: [],
  },
] as const;

export const erc20Abi = [
  {
    type: "function",
    name: "balanceOf",
    stateMutability: "view",
    inputs: [{ name: "account", type: "address" }],
    outputs: [{ type: "uint256" }],
  },
] as const;
