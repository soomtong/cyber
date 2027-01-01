use crypto

pair := crypto.generate(.ed25519)
pair.alg = .ecdsa_p256
_ = pair.sign('m')

--cytest: panic
--panic: The key pair is not valid: its secret key does not give its public key for `SignAlg.ecdsa_p256`.
--
--[trace]
--crypto:170:9 KeyPair.sign:
--        panic('The key pair is not valid: its secret key does not give its public key for `%{self.alg}`.')
--        ^
--crypto:165:12 KeyPair.sign:
--    return self.sign(msg.span())
--           ^
--@MainPath():5:5 main:
--_ = pair.sign('m')
--    ^
